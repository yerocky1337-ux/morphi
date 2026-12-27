import pathlib
import subprocess
import tempfile
import unittest


class ScheduledDigestTests(unittest.TestCase):
    def test_schedule_retries_and_owner_change(self):
        desktop = pathlib.Path(__file__).resolve().parents[2]
        source = (desktop / "Sources/AssistantExtras.swift").read_text()
        model = source[source.index("struct ScheduledTask:"):source.index("/// Утренняя сводка:")]
        model = model.replace("UserDefaults.standard", "testDefaults")
        stubs = '''import Foundation
import CryptoKit
let suiteName = "nora.test." + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suiteName)!
final class TelegramBridge {
    static let shared = TelegramBridge(); static var chatID: Int64? = 42; static var token: String? = "test-token"
    var completions: [(Bool) -> Void] = []; var sent = 0
    func send(_ text: String, completion: ((Bool) -> Void)? = nil) { sent += 1; if let completion { completions.append(completion) } }
}
struct VoiceItem { var pending: Bool; var reply: String }
final class Monitor { static let shared = Monitor(); var voiceHistory: [VoiceItem] = []; var spokenAnswer = ""; func logCommand(_ text: String) {}; func handleTranscript(_ text: String) -> Bool { true }; func toast(_ text: String) {}; func speak(_ text: String) {} }
enum DayStory { struct Story { var plain: String }; static func story(for day: Date) -> Story { Story(plain: "summary") } }
enum DailyBrief { static func make() -> String { "" } }
'''
        checks = '''import Foundation
let now = Date()
let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
Schedule.setTelegramDaily(enabled: true, hour: parts.hour!, minute: parts.minute!)
Schedule.setTelegramDaily(enabled: true, hour: parts.hour!, minute: parts.minute!)
precondition(Schedule.tasks.count == 1)
Schedule.tick(now: now)
precondition(TelegramBridge.shared.sent == 1)
Schedule.tick(now: now.addingTimeInterval(10))
precondition(TelegramBridge.shared.sent == 1)
TelegramBridge.shared.completions.removeFirst()(false)
Schedule.tick(now: Date().addingTimeInterval(31))
precondition(TelegramBridge.shared.sent == 2)
TelegramBridge.chatID = 43
TelegramBridge.shared.completions.removeFirst()(false)
Schedule.tick(now: Date().addingTimeInterval(90))
precondition(TelegramBridge.shared.sent == 2)
precondition(!Schedule.telegramDailyDestinationMatches)
testDefaults.removePersistentDomain(forName: suiteName)
print("Schedule retry integration checks passed")
'''
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp)
            (path / "Model.swift").write_text(stubs + model)
            (path / "main.swift").write_text(checks)
            subprocess.run(["xcrun", "swiftc", str(desktop / "Sources/ScheduledDigest.swift"), str(path / "Model.swift"), str(path / "main.swift"), "-o", str(path / "test")], check=True)
            subprocess.run([str(path / "test")], check=True)

    def test_due_and_outbox(self):
        desktop = pathlib.Path(__file__).resolve().parents[2]
        source = (desktop / "Sources/AssistantExtras.swift").read_text()
        model = "import Foundation\n" + source[source.index("struct ScheduledTask:"):source.index("\nenum Schedule {")]
        checks = '''import Foundation
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}
var task = ScheduledTask(hour: 22, minute: 0, request: "история дня")
precondition(task.isDue(now: date(14, 22), calendar: calendar))
precondition(!task.isDue(now: date(15, 0), calendar: calendar))
task.telegramDailyDigest = true
precondition(task.isDue(now: date(15, 0), calendar: calendar))
precondition(!task.isDue(now: date(15, 1), calendar: calendar))
task.lastRun = date(14, 22)
precondition(!task.isDue(now: date(15, 0), calendar: calendar))
task.digestLastDay = date(14, 0)
task.hour = 23
precondition(!task.isDue(now: date(14, 23), calendar: calendar))
task.lastRun = date(15, 0, 30)
task.hour = 22
precondition(task.isDue(now: date(15, 22), calendar: calendar))
let old = Data("{\\"hour\\":22,\\"minute\\":0,\\"request\\":\\"история дня\\",\\"id\\":\\"old\\",\\"weekdays\\":[],\\"toTelegram\\":true,\\"aloud\\":false,\\"enabled\\":true}".utf8)
precondition((try! JSONDecoder().decode(ScheduledTask.self, from: old)).telegramDailyDigest == nil)
let now = date(14, 22)
let entry = ScheduledDigestOutbox.Entry(id: "task:day", taskID: "task", chatID: 42, botHash: "bot", text: "summary", expires: now.addingTimeInterval(10800), retryAt: now)
var queue = ScheduledDigestOutbox()
queue.enqueue(entry); queue.enqueue(entry)
precondition(queue.entries.count == 1)
precondition(queue.next(now: now, excluding: [entry.id]) == nil)
queue.complete(id: entry.id, success: false, now: now)
precondition(queue.next(now: now.addingTimeInterval(29), excluding: []) == nil)
precondition(queue.next(now: now.addingTimeInterval(30), excluding: []) != nil)
queue = try! JSONDecoder().decode(ScheduledDigestOutbox.self, from: JSONEncoder().encode(queue))
queue.prune(now: now, chatID: nil, botHash: nil)
precondition(queue.entries.count == 1)
var changedOwner = queue
changedOwner.prune(now: now, chatID: 43, botHash: "bot")
precondition(changedOwner.entries.isEmpty)
var changedBot = queue
changedBot.prune(now: now, chatID: 42, botHash: "other")
precondition(changedBot.entries.isEmpty)
queue.complete(id: entry.id, success: true, now: now)
queue.enqueue(entry)
precondition(queue.next(now: now.addingTimeInterval(31), excluding: []) == nil)
precondition(queue.entries.first!.text.isEmpty)
queue.prune(now: now.addingTimeInterval(10800), chatID: 42, botHash: "bot")
precondition(queue.entries.isEmpty)
print("Scheduled digest checks passed")
'''
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp)
            (path / "Model.swift").write_text(model)
            (path / "main.swift").write_text(checks)
            subprocess.run(["xcrun", "swiftc", str(desktop / "Sources/ScheduledDigest.swift"), str(path / "Model.swift"), str(path / "main.swift"), "-o", str(path / "test")], check=True)
            subprocess.run([str(path / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
