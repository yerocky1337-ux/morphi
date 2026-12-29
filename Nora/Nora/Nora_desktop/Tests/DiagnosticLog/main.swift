import Foundation

let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: dir) }
let file = dir.appendingPathComponent("ring")
let json = dir.appendingPathComponent("export.json")
let plain = dir.appendingPathComponent("export.txt")
let store = try DiagnosticLogStore(url: file, capacity: 2)
let samples = ["sk-proj-secret_1", "AIzaSecret-2", "ghp_token3", "Bearer abc.123+/==",
               "user+tag@example.org", "192.168.10.11", "/Users/Jane Doe"]
for sample in samples {
    precondition(DiagnosticRedactor.redact(sample) == "[REDACTED]")
}
for i in 0..<5 { try await store.append(.info, "event \(i)") }
try await store.append(.error, samples.joined(separator: " ") + "/Library")
let restored = try DiagnosticLogStore(url: file, capacity: 2)
let entries = await restored.snapshot()
precondition(entries.count == 2 && entries.first?.message == "event 4")
precondition(entries[1].message == Array(repeating: "[REDACTED]", count: 7).joined(separator: " ") + "/Library")
try await restored.export(.json, to: json)
try await restored.export(.text, to: plain)
for path in [file, json, plain] {
    let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
    precondition(attributes[.posixPermissions] as? Int == 0o600)
    let data = try Data(contentsOf: path)
    let text = String(decoding: data, as: UTF8.self)
    precondition(text.contains("event 4") && !text.contains("event 3"))
    for sample in samples + ["abc.123", "Jane Doe"] { precondition(!text.contains(sample)) }
    if path != plain {
        let decoded = try JSONDecoder().decode([DiagnosticEntry].self, from: data)
        precondition(decoded == entries)
    }
}
print("DiagnosticLog PASS")
