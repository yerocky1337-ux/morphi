import Foundation

struct MeetingSession: Codable, Sendable {
    let id: UUID
    let title: String
    let started: Date
    let wav: URL
    var ended: Date?
    var allowCloudSummary: Bool = false
}

struct MeetingTranscriptSegment: Codable, Sendable {
    let seconds: Double
    let text: String
}

struct MeetingSummaryResult: Codable, Sendable {
    let highlights: [String]
    let actionItems: [String]

    func note(title: String) -> String {
        ([title, "Конспект"] + highlights.map { "• " + $0 }
            + ["Задачи"] + actionItems.map { "☐ " + $0 }).joined(separator: "\n")
    }
}

struct MeetingModeEngine: Sendable {
    typealias Whisper = @Sendable (URL) async throws -> [MeetingTranscriptSegment]
    typealias Cloud = @Sendable ([MeetingTranscriptSegment]) async throws -> MeetingSummaryResult
    var directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Nora/Meetings")
    let whisper: Whisper
    var cloud: Cloud? = nil

    func session(title: String, now: Date = Date()) -> MeetingSession {
        let id = UUID()
        return MeetingSession(id: id, title: title, started: now,
                              wav: directory.appendingPathComponent(id.uuidString + ".wav"))
    }

    func finish(_ session: MeetingSession, recording: URL, now: Date = Date()) throws -> MeetingSession {
        var result = session
        result.ended = now
        let data = try Data(contentsOf: recording, options: .mappedIfSafe)
        guard data.count > 44, data.starts(with: "RIFF".utf8),
              data[8..<12].elementsEqual("WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        try PrivateSecretsFile.replace(data, at: result.wav)
        try PrivateSecretsFile.replace(JSONEncoder().encode(result),
                                       at: result.wav.deletingPathExtension().appendingPathExtension("json"))
        return result
    }

    func analyze(_ session: MeetingSession) async throws -> ([MeetingTranscriptSegment], MeetingSummaryResult) {
        let segments = try await whisper(session.wav).sorted { $0.seconds < $1.seconds }
        if session.allowCloudSummary, let cloud {
            return (segments, try await cloud(segments))
        }
        var highlights = [String]()
        var tasks = [String]()
        for segment in segments {
            for part in segment.text.components(separatedBy: CharacterSet(charactersIn: ".!?\n;")) {
                let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                if let range = text.range(of: #"(?i)^(?:задача|нужно|надо|поручение|todo|action item|we need to)[:\s-]+"#,
                                          options: .regularExpression) {
                    let task = String(text[range.upperBound...])
                    if !task.isEmpty && !tasks.contains(task) { tasks.append(task) }
                } else if highlights.count < 6 && !highlights.contains(text) {
                    highlights.append(text)
                }
            }
        }
        return (segments, MeetingSummaryResult(highlights: highlights, actionItems: tasks))
    }
}
