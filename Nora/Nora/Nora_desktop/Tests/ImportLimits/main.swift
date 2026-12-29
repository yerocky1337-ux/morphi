import Foundation

let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try Data([1]).write(to: file)
defer { try? FileManager.default.removeItem(at: file) }
let handle = try FileHandle(forWritingTo: file)
defer { try? handle.close() }
precondition(ImportLimits.read(file, maxBytes: 1) == Data([1]))
for limit in [ImportLimits.theme, ImportLimits.text, ImportLimits.document, ImportLimits.media] {
    try handle.truncate(atOffset: UInt64(limit))
    precondition(ImportLimits.accepts(file, maxBytes: limit))
    try handle.truncate(atOffset: UInt64(limit + 1))
    precondition(ImportLimits.read(file, maxBytes: limit) == nil)
}
precondition(!ImportLimits.accepts(file.deletingLastPathComponent(), maxBytes: ImportLimits.media))
print("ImportLimits checks passed")
