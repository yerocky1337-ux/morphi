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

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let card = ProactiveCard(kind: .deadline, id: "1", text: "Отчёт")
let engine = try ProactiveCardEngine(file: file, calendar: calendar)
var policy = ProactiveCardPolicy(quietMode: true, cooldown: 60, dailyLimit: 2)
try engine.configure(policy)
try check(!engine.present(card, now: now))
policy.quietMode = false
policy.enabled.remove(.deadline)
try engine.configure(policy)
try check(!engine.present(card, now: now))
policy.enabled.insert(.deadline)
try engine.configure(policy)
try check(!engine.present(card, now: Date(timeIntervalSince1970: 0)))
try check(!engine.present(card, now: now.addingTimeInterval(36000)))
try check(engine.present(card, now: now))
try check(!engine.present(card, now: now.addingTimeInterval(59)))
try engine.snooze(card, until: now.addingTimeInterval(120))
let next = try ProactiveCardEngine(file: file, calendar: calendar)
try check(!next.present(card, now: now.addingTimeInterval(60)))
try check(next.present(card, now: now.addingTimeInterval(120)))
try check(!next.present(card, now: now.addingTimeInterval(180)))
try check(next.present(card, now: now.addingTimeInterval(86400)))
try next.dismiss(card)
try check(!ProactiveCardEngine(file: file, calendar: calendar).present(card, now: now.addingTimeInterval(172800)))
try verifyPrivate(file)
