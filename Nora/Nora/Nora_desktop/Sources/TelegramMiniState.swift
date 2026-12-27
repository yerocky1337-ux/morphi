import Foundation
import CryptoKit

enum TelegramMiniState {
    private static func number(_ value: Double) -> Double { value.isFinite ? value : 0 }
    private static func target(_ index: Int, _ text: String) -> String {
        "\(index):" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func make() -> [String: Any] {
        let m = Monitor.shared
        let snapshot = m.snap
        let scenarios = ScenarioStore.all
        var state: [String: Any] = [:]
        state["device"] = ["name": String(m.hostName.prefix(120)), "cpu": number(snapshot.cpu_load * 100),
                       "ram_used": number(snapshot.ram_used_gb), "ram_total": number(snapshot.ram_total_gb),
                       "disk_free": number(snapshot.disk_free_gb), "volume": number(m.volume * 100), "muted": m.isMuted]
        state["music"] = ["title": String(m.trackTitle.prefix(200)), "artist": String(m.trackArtist.prefix(200)),
                      "playing": m.isPlaying, "position": number(m.trackPosition), "duration": number(m.trackDuration),
                      "volume": number(m.volume * 100),
                      "playlists": m.playlists.prefix(50).map { ["id": $0.id, "name": String($0.name.prefix(150)), "count": $0.tracks.count] as [String: Any] }]
        state["todos"] = m.todos.prefix(50).map { ["id": $0.id, "text": String($0.text.prefix(500)), "done": $0.done] as [String: Any] }
        state["notes"] = m.notes.enumerated().prefix(50).map { ["target": target($0.offset, $0.element), "text": String($0.element.prefix(500))] }
        state["shopping"] = m.shopping.enumerated().prefix(50).map { item in
                ["target": target(item.offset, item.element.name + "\u{0}" + (item.element.done ? "1" : "0")),
                 "name": String(item.element.name.prefix(500)), "done": item.element.done] as [String: Any]
            }
        state["reminders"] = m.reminders.prefix(50).map { ["id": $0.id, "text": String($0.text.prefix(500)), "due": $0.due.timeIntervalSince1970, "done": $0.done] as [String: Any] }
        state["timers"] = m.timers.prefix(50).map { ["id": $0.id, "title": String($0.title.prefix(150)), "remaining": number($0.remaining), "running": $0.running, "fired": $0.fired] as [String: Any] }
        state["alarms"] = m.alarms.prefix(50).map { ["id": $0.id, "time": $0.time.timeIntervalSince1970, "label": String($0.label.prefix(500)), "enabled": $0.enabled] as [String: Any] }
        state["events"] = m.events.prefix(50).map { ["id": $0.id, "title": String($0.title.prefix(500)), "start": $0.start.timeIntervalSince1970, "all_day": $0.allDay] as [String: Any] }
        state["scenarios"] = scenarios.prefix(50).map { ["id": $0.id, "name": String($0.name.prefix(150)), "count": $0.steps.count] as [String: Any] }
        state["meta_counts"] = ["todos": m.todos.count, "notes": m.notes.count, "shopping": m.shopping.count,
                            "reminders": m.reminders.count, "timers": m.timers.count, "alarms": m.alarms.count,
                            "events": m.events.count, "scenarios": scenarios.count, "playlists": m.playlists.count]
        return state
    }
}
