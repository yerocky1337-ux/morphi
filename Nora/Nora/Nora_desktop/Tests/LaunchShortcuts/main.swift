import Foundation

func check(_ condition: Bool, _ name: String) {
    precondition(condition, name)
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let storage = root.appendingPathComponent("shortcuts.json")
let url = try LaunchShortcuts.link(" https://example.org/Report?year=2026 ")
check(url.absoluteString == "https://example.org/Report?year=2026", "URL is not rewritten")
check((try? LaunchShortcuts.link("javascript:void(0)")) == nil, "Reject script links")
let original = root.appendingPathComponent("Договор.txt")
let renamed = root.appendingPathComponent("Новый договор.txt")
try Data("sample".utf8).write(to: original)
var store = try LaunchShortcuts.read(from: storage)
try store.save(id: nil, name: "Мой  проект", target: .file(.init(file: original)))
let id = store.entries[0].id
check((try? store.save(id: nil, name: "МОЙ проект", target: .link(url))) == nil, "Prevent ambiguous duplicates")
try store.write(to: storage)
try FileManager.default.moveItem(at: original, to: renamed)
var copy = try LaunchShortcuts.read(from: storage)
guard case .file(let bookmark) = copy.entries[0].target else { fatalError("bookmark lost") }
check(try bookmark.resolve().url.standardizedFileURL.path == renamed.standardizedFileURL.path, "Follow moved file")
try copy.save(id: id, name: "Сайт проекта", target: .link(url))
try copy.save(id: nil, name: "Папка", target: .file(.init(file: root)))
try copy.write(to: storage)
copy = try LaunchShortcuts.read(from: storage)
check(copy.entries[0].id == id && copy.entries[0].target == .link(url), "Edit retains the identity")
guard case .file(let folder) = copy.entries[1].target else { fatalError("folder bookmark lost") }
check(try folder.resolve().url.standardizedFileURL.path == root.standardizedFileURL.path, "Open folder after reload")
copy.remove(id)
try copy.write(to: storage)
check(try LaunchShortcuts.read(from: storage).entries.count == 1, "Removal persists")
print("PASS: link, file and folder shortcuts persist, follow moves and retain identity on edit")
