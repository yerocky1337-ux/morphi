import Foundation

func check(_ condition: Bool, _ message: String) {
    if !condition { fatalError(message) }
}

func item(_ id: String, _ text: String, category: MemoryCategory = .facts, pinned: Bool = false) -> MemoryItem {
    MemoryItem(id: id, text: text, category: category.rawValue, created: Date(timeIntervalSince1970: 10),
               source: "вручную", pinned: pinned)
}

let current = item("existing", "Люблю кофе")
let duplicate = item("second", "ЛЮБЛЮ  кофе", pinned: true)
let collision = item("existing", "Люблю чай")
let reserved = item("orphaned-skill", "Встреча завтра", category: .dates)
let skill = item("skill", "Умею открыть приложение", category: .skills)
let encoded = try JSONEncoder().encode(MemoryArchive(items: [duplicate, collision, reserved, skill]))
let archive = try MemoryArchive.decode(encoded)
check(archive.items == [duplicate, collision, reserved], "Round trip preserves only personal entries")
let merged = archive.plan(into: [current, skill], merge: true, reservedIDs: [reserved.id])
check(merged.duplicates == 1 && merged.additions == 2, "Preview counts new entries and duplicates")
check(merged.result[0].id == current.id && merged.result[0].isPinned, "Merge preserves the existing record and pin")
check(merged.result[1] == skill, "Import preserves existing skills")
check(merged.result[2].id != collision.id && merged.result[2].text == collision.text, "ID conflict preserves both facts")
check(merged.result[3].id != reserved.id, "Imported records cannot activate a learned skill")
let all = archive.plan(into: [current], merge: false)
check(all.additions == 3 && all.result.count == 4 && all.result[1] == duplicate, "Keep all preserves every record")
let unicode = MemoryArchive(items: [item("new", "все"), item("next", " ВСЁ ")])
check(unicode.plan(into: [], merge: true).additions == 2, "Distinct words with ё and е remain distinct")
let repeated = MemoryArchive(items: [current, duplicate])
check(repeated.plan(into: [], merge: true).additions == 1, "Preview includes duplicates within the archive")

let versioned = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
var unsupported = versioned
unsupported["version"] = 2
check((try? MemoryArchive.decode(JSONSerialization.data(withJSONObject: unsupported))) == nil, "Unknown version rejected")
var injected = versioned
injected["items"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([skill]))
check((try? MemoryArchive.decode(JSONSerialization.data(withJSONObject: injected))) == nil, "Skill-bearing archive rejected")

let suite = "NoraMemoryArchiveTest.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
defer { try? FileManager.default.removeItem(at: directory) }
check(try MemoryStore.read(from: defaults) == nil, "Absent memory is available for legacy migration")
defaults.set(try JSONEncoder().encode([current]), forKey: MemoryStore.key)
check(try MemoryStore.read(from: defaults) == [current], "Existing production format still loads")

let damaged = Data([0x7b, 0xff])
defaults.set(damaged, forKey: MemoryStore.key)
do {
    _ = try MemoryStore.read(from: defaults)
    fatalError("Damaged defaults should throw")
} catch {}
do {
    try MemoryStore.write([current], to: defaults)
    fatalError("Ordinary writes should preserve damaged data")
} catch {}
check(defaults.data(forKey: MemoryStore.key) == damaged, "Failed operations leave original bytes intact")

let blocked = directory.appendingPathComponent("not-a-directory")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
try Data().write(to: blocked)
do {
    try MemoryStore.write([current], to: defaults, recoveryDirectory: blocked)
    fatalError("Failed backup should reject recovery")
} catch {}
check(defaults.data(forKey: MemoryStore.key) == damaged, "Failed backup must not overwrite original")

let saved = try MemoryStore.write([current], to: defaults, recoveryDirectory: directory)!
let recovered = try PropertyListSerialization.propertyList(from: Data(contentsOf: saved), options: [], format: nil) as? [String: Data]
check(recovered?["memory"] == damaged, "Recovery keeps original bytes")
let mode = try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as? NSNumber
check(mode?.intValue == 0o600, "Recovery backup is private")
check(try MemoryStore.read(from: defaults) == [current], "Recovered entries round trip through production storage")

defaults.set("legacy bad type", forKey: MemoryStore.key)
let typed = try MemoryStore.write([current], to: defaults, recoveryDirectory: directory)!
let typedBackup = try PropertyListSerialization.propertyList(from: Data(contentsOf: typed), options: [], format: nil) as? [String: String]
check(typedBackup?["memory"] == "legacy bad type", "Recovery preserves unexpected stored types")
check(typed != saved && FileManager.default.fileExists(atPath: saved.path), "Further recovery preserves the first backup")
print("PASS: memory archive round trip, duplicates, skill IDs, and non-destructive storage recovery")
