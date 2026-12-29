import pathlib
import subprocess
import tempfile
import unittest


class RemoteCommandContextTests(unittest.TestCase):
    def test_actual_worker_closure(self):
        root = pathlib.Path(__file__).resolve().parents[2]
        source = (root / "Sources/Monitor+Chat.swift").read_text()
        start = source.index("        worker.localCommand = { [weak self] phrase in")
        end = source.index("        worker.memory =", start)
        closure = source[start:end]
        harness = '''import Foundation

enum RemoteContext { static var fromTelegram = false }
enum CommandInput { case text, voice }
struct Scenario { let id: String }
enum ScenarioStore {
    static func match(_ text: String) -> Scenario? {
        text == "scenario" ? Scenario(id: "blocked") : nil
    }
}
enum TelegramControl {
    static var calls = 0
    static func response(command: String) -> String? {
        calls += 1
        precondition(command == "/scenario blocked")
        return "Сценарий содержит команды"
    }
}
final class Worker { var localCommand: ((String) -> String)? }
final class Monitor {
    var voiceHistoryGeneration = UUID()
    var observed: [Bool] = []
    var origins: [CommandInput?] = []
    func answer(for phrase: String, commandInput: CommandInput?) -> String {
        observed.append(RemoteContext.fromTelegram)
        origins.append(commandInput)
        return "answered"
    }
    func make(_ remoteRequest: Bool, commandInput: CommandInput = .text) -> Worker {
        let generation = voiceHistoryGeneration
        let worker = Worker()
''' + closure + '''
        return worker
    }
}
let monitor = Monitor()
let remote = monitor.make(true)
RemoteContext.fromTelegram = false
precondition(remote.localCommand!("ordinary") == "answered")
precondition(monitor.observed == [true])
precondition(!RemoteContext.fromTelegram)
precondition(remote.localCommand!("scenario") == "Сценарий содержит команды")
precondition(TelegramControl.calls == 1 && monitor.observed.count == 1)
precondition(remote.localCommand!("Сохрани напоминание").contains("только пользователь"))
precondition(remote.localCommand!("Отмени напоминание").contains("только пользователь"))
precondition(monitor.observed == [true])

let local = monitor.make(false)
RemoteContext.fromTelegram = true
precondition(local.localCommand!("ordinary") == "answered")
precondition(monitor.observed == [true, false])
precondition(monitor.origins == [nil, .text])
precondition(RemoteContext.fromTelegram)
monitor.voiceHistoryGeneration = UUID()
precondition(remote.localCommand!("scenario") == "Разговор изменился.")
precondition(local.localCommand!("ordinary") == "Разговор изменился.")
precondition(TelegramControl.calls == 1 && monitor.observed.count == 2)
print("RemoteCommandContext checks passed")
'''
        with tempfile.TemporaryDirectory() as temp:
            path = pathlib.Path(temp)
            (path / "main.swift").write_text(harness)
            executable = path / "remote-check"
            subprocess.run(
                ["xcrun", "swiftc", str(root / "Sources/ReminderSchedule.swift"),
                 str(path / "main.swift"), "-o", str(executable)], check=True
            )
            subprocess.run([str(executable)], check=True)


    def test_actual_cancel_remote_method(self):
        root = pathlib.Path(__file__).resolve().parents[2]
        source = (root / "Sources/Monitor+Chat.swift").read_text()
        start = source.index("    func cancelTelegramAgent() {")
        end = source.index("    func cancelAgent()", start)
        method = source[start:end]
        harness = """import Foundation
final class Worker {
    var cancelled = false
    func cancel() { cancelled = true }
}
struct Exchange { var pending: Bool; var reply: String }
final class Monitor {
    var activeAgentRemote = false
    var agentRunning = false
    var voiceHistoryGeneration = UUID()
    var agent: Worker?
    var textChatTask: Task<Void, Never>?
    var voiceHistory: [Exchange] = []
    var voiceStatus = "original"
    var notifications = 0
    func notifyObservers() { notifications += 1 }
""" + method + """
}
let m = Monitor()
let remote = Worker()
let remoteText = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: 1_000_000_000) }
m.textChatTask = remoteText
m.activeAgentRemote = true
m.agentRunning = true
m.agent = remote
m.voiceHistory = [Exchange(pending: true, reply: "Думаю…"), Exchange(pending: false, reply: "Ответ")]
let old = m.voiceHistoryGeneration
m.cancelTelegramAgent()
precondition(remote.cancelled && m.agent == nil && !m.agentRunning && !m.activeAgentRemote)
precondition(remoteText.isCancelled && m.textChatTask == nil)
precondition(m.voiceHistoryGeneration != old)
precondition(!m.voiceHistory[0].pending && m.voiceHistory[0].reply.contains("отменён"))
precondition(m.voiceHistory[1].reply == "Ответ" && m.notifications == 1)

let local = Worker()
let localText = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: 1_000_000_000) }
m.textChatTask = localText
m.agent = local
m.agentRunning = true
m.activeAgentRemote = false
m.voiceHistory = [Exchange(pending: true, reply: "local")]
let localGeneration = m.voiceHistoryGeneration
m.cancelTelegramAgent()
precondition(!local.cancelled && m.agent === local && m.agentRunning)
precondition(!localText.isCancelled && m.textChatTask != nil)
localText.cancel()
m.textChatTask = nil
precondition(m.voiceHistoryGeneration == localGeneration && m.voiceHistory[0].pending)
precondition(m.voiceHistory[0].reply == "local" && m.notifications == 1)

m.agent = nil
m.activeAgentRemote = true
m.agentRunning = true
m.cancelTelegramAgent()
precondition(!m.agentRunning && !m.activeAgentRemote && m.voiceHistoryGeneration != localGeneration)
precondition(!m.voiceHistory[0].pending && m.notifications == 2)
print("CancelTelegramAgent checks passed")
"""
        with tempfile.TemporaryDirectory() as temp:
            path = pathlib.Path(temp)
            (path / "main.swift").write_text(harness)
            executable = path / "cancel-check"
            subprocess.run(["xcrun", "swiftc", str(path / "main.swift"), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)


if __name__ == "__main__":
    unittest.main()
