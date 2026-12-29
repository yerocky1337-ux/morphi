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

let topics: [NewsTopic] = [.tech, .world, .science, .economy, .culture, .sports, .local, .other]
check(["ИИ", "Саммит", "Наука", "Инфляция", "Кино", "Футбол", "Местные", "Обзор"]
    .map(NewsTopicClassifier.classify) == topics)
let cache = NewsOfflineCache(file: file, ttl: 60, maxItems: 2)
try check(cache.read(now: now).isEmpty)
func article(_ id: String, _ age: Double) -> NewsOfflineCache.Article {
    .init(id: id, title: id, body: "Текст", cachedAt: now.addingTimeInterval(-age))
}
try cache.store([article("Кино", 30), article("Обзор", 40)], now: now)
try cache.store([article("Кино", 10), article("ИИ", 0)], now: now)
try check(cache.read(now: now).map(\.id) == ["ИИ", "Кино"])
try check(cache.read(topic: .culture, now: now).count == 1)
try check(cache.read(now: now.addingTimeInterval(50)).count == 1)
try check(cache.read(now: now.addingTimeInterval(60)).isEmpty)
try verifyPrivate(file)
check(NewsSpeechFormatter.speech(title: "<b>Тема</b>", body:
    "<script>bad()</script> [Новости](https://a) &amp; текст https://b") == "Тема. Новости & текст")
check(NewsSpeechFormatter.speech(title: "Что нового?") == "Что нового?")
