import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let file = root.appendingPathComponent("test.json")
let now = Date(timeIntervalSince1970: 43200)
func check(_ value: Bool, line: UInt = #line) {
    precondition(value, "Failure at line \(line)")
}
func verifyPrivate(_ url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    check(attributes[.posixPermissions] as? Int == 0o600)
}

let engine = MeetingModeEngine(directory: root, whisper: { url in
    precondition(FileManager.default.fileExists(atPath: url.path))
    return [.init(seconds: 2, text: "Нужно отправить отчёт. Задача: отправить отчёт"),
            .init(seconds: 1, text: "Решили начать в мае.")]
}, cloud: { _ in .init(highlights: ["cloud"], actionItems: []) })
let initial = engine.session(title: "План", now: now)
check(!initial.allowCloudSummary)
let wav = root.appendingPathComponent("input.wav")
try PrivateSecretsFile.replace(Data("RIFF0000WAVE".utf8) + Data(repeating: 0, count: 40), at: wav)
var session = try engine.finish(initial, recording: wav, now: now.addingTimeInterval(10))
try verifyPrivate(session.wav)
let metadata = session.wav.deletingPathExtension().appendingPathExtension("json")
try verifyPrivate(metadata)
try check(JSONDecoder().decode(MeetingSession.self, from: Data(contentsOf: metadata)).ended == session.ended)
let (segments, summary) = try await engine.analyze(session)
check(segments.first?.seconds == 1 && summary.highlights == ["Решили начать в мае"])
check(summary.actionItems == ["отправить отчёт"])
check(summary.note(title: session.title).contains("☐ отправить отчёт"))
session.allowCloudSummary = true
try await check(engine.analyze(session).1.highlights == ["cloud"])
