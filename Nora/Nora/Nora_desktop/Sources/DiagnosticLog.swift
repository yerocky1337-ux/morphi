import Foundation

enum DiagnosticLevel: String, Codable, Sendable {
    case debug, info, warning, error
}

struct DiagnosticEntry: Codable, Sendable, Equatable {
    let timestamp: Date
    let level: DiagnosticLevel
    let message: String
}

enum DiagnosticRedactor {
    private static let patterns = [
        #"(?i)\bbearer\s+[^\s"',;]+"#,
        #"[\p{L}\p{N}._%+\-]+@[\p{L}\p{N}.\-]+"#,
        #"/Users/[^/\r\n]+"#,
        #"(?:sk-|AIza|ghp_)[A-Za-z0-9._\-]+"#,
        #"(?<!\d)(?:\d{1,3}\.){3}\d{1,3}(?!\d)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func redact(_ message: String) -> String {
        patterns.reduce(message) { text, pattern in
            pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                             withTemplate: "[REDACTED]")
        }
    }
}

// One writer per URL. Persist the ring in chronological order for simple recovery.
actor DiagnosticLogStore {
    private let url: URL
    private let capacity: Int
    private var entries: [DiagnosticEntry]
    private var oldest = 0

    private static func clean(_ entry: DiagnosticEntry) -> DiagnosticEntry {
        let safe = DiagnosticRedactor.redact(entry.message)
        return DiagnosticEntry(timestamp: entry.timestamp, level: entry.level,
                               message: String(decoding: safe.utf8.prefix(4096), as: UTF8.self))
    }

    init(url: URL, capacity: Int = 500) throws {
        precondition(capacity > 0)
        self.url = url
        self.capacity = capacity
        do {
            let saved = try JSONDecoder().decode([DiagnosticEntry].self, from: Data(contentsOf: url))
            let restored = saved.suffix(capacity).map(Self.clean)
            try PrivateSecretsFile.replace(JSONEncoder().encode(restored), at: url)
            entries = restored
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            entries = []
        }
    }

    func snapshot() -> [DiagnosticEntry] {
        Array(entries[oldest...] + entries[..<oldest])
    }

    func append(_ level: DiagnosticLevel, _ message: String) throws {
        let entry = Self.clean(DiagnosticEntry(timestamp: Date(), level: level, message: message))
        let previous = entries.count == capacity ? entries[oldest] : nil
        if previous != nil {
            entries[oldest] = entry
            oldest = (oldest + 1) % capacity
        } else {
            entries.append(entry)
        }
        do {
            try PrivateSecretsFile.replace(JSONEncoder().encode(snapshot()), at: url)
        } catch {
            if let previous {
                oldest = (oldest + capacity - 1) % capacity
                entries[oldest] = previous
            } else {
                entries.removeLast()
            }
            throw error
        }
    }

    enum Format { case text, json }

    func export(_ format: Format, to destination: URL) throws {
        guard destination.standardizedFileURL != url.standardizedFileURL else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let data: Data
        switch format {
        case .json:
            data = try JSONEncoder().encode(snapshot())
        case .text:
            let formatter = ISO8601DateFormatter()
            let lines = snapshot().map { entry in
                let message = entry.message.components(separatedBy: .newlines).joined(separator: " ")
                return "\(formatter.string(from: entry.timestamp)) [\(entry.level.rawValue)] \(message)"
            }
            data = Data(lines.joined(separator: "\n").utf8)
        }
        try PrivateSecretsFile.replace(data, at: destination)
    }
}
