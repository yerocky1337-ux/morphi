import Foundation

final class Monitor {
    static let shared = Monitor()
    struct Snapshot {
        var cpu_load = 0.1, ram_used_gb = 1.0, ram_total_gb = 8.0, disk_free_gb = 100.0
    }
    struct Todo { var id = UUID().uuidString; var text: String; var done = false }
    struct Reminder: Codable { var id = UUID().uuidString; var text: String; var due = Date(); var done = false }
    struct Timer { var id = UUID().uuidString; var title: String; var remaining = 10.0; var fired = false; var running = true }
    typealias ReminderItem = Reminder
    struct ShopItem { var name: String; var done = false }
    struct AlarmItem: Codable { var id: String; var time: Date; var label: String; var enabled = true; var repeatDaily = false }
    struct EventItem: Codable { var id: String; var title: String; var start: Date; var allDay = true }
    struct Track { var path: String; var displayName: String }
    struct Playlist { var id: String; var name: String; var tracks: [Track] }
    var playlists: [Playlist] = []
    var currentTrackPath: String? = nil
    var trackPosition = 0.0
    var trackDuration = 0.0
    func playPlaylist(at index: Int, startingAt track: Int = 0) -> String { calls.append("playlist"); return "Начато" }
    func seek(to value: Double) { calls.append("seek") }
    var notes: [String] = []
    var shopping: [ShopItem] = []
    var alarms: [AlarmItem] = []
    var events: [EventItem] = []
    var noteSaveError: String?
    func addNote(_ value: String) { notes.insert(value, at: 0) }
    func removeNote(at index: Int) { notes.remove(at: index) }
    func addShopItem(_ value: String) { shopping.append(ShopItem(name: value)) }
    func toggleShopItem(_ index: Int, done: Bool) { shopping[index].done = done }
    func removeReminder(_ index: Int) { reminders.remove(at: index) }
    func setReminderDone(_ index: Int, _ done: Bool) { reminders[index].done = done }
    func addAlarm(at date: Date, label: String, daily: Bool) { alarms.append(AlarmItem(id: UUID().uuidString, time: date, label: label, repeatDaily: daily)) }
    func removeAlarm(_ index: Int) { alarms.remove(at: index) }
    func setAlarmEnabled(_ index: Int, _ on: Bool) { alarms[index].enabled = on }
    func removeEvent(at index: Int) { events.remove(at: index) }
    func addEvent(_ title: String, on day: Date) { events.append(EventItem(id: UUID().uuidString, title: title, start: day)) }
    var snap = Snapshot()
    var localIP = "192.168.1.2", downloadMBs = 0.1, uploadMBs = 0.2
    func runningApplications() -> [(name: String, icon: String?, bundleId: String)] { [] }
    var hostName = "Test Mac", osVersion = "test", uptimeText = "1 мин"
    var volume = 0.5, isMuted = false
    var nowPlayingSource: String? = nil
    var trackTitle = "", trackArtist = ""
    var isPlaying = false
    var todos: [Todo] = [], reminders: [Reminder] = [], timers: [Timer] = []
    var calls: [String] = []
    func toggleTodo(_ index: Int, done: Bool) { todos[index].done = done; calls.append("done") }
    func toggleTimer(_ index: Int) { timers[index].running.toggle(); calls.append("timerToggle") }
    func togglePlay() { calls.append("play") }
    func nextTrack() { calls.append("next") }
    func previousTrack() { calls.append("previous") }
    func setVolume(_ value: Double) -> Bool { calls.append("volume"); volume = value; return true }
    func setMuted(_ value: Bool) -> Bool { calls.append("mute"); isMuted = value; return true }
    func logCommand(_ text: String) { calls.append("log") }
    func addTimer(title: String, seconds: Double) { calls.append("timer:\(seconds)") }
    func addTodo(_ text: String, due: Date?, priority: Int) { calls.append("todo:\(text)") }
    func addReminder(_ text: String, in seconds: Double) { calls.append("remind:\(seconds):\(text)") }
    static func clock(_ seconds: Double) -> String { "00:10" }
}

struct Scenario {
    struct Step {
        enum Kind { case command, site, app, folder }
        let kind: Kind
        let target: String
        let title: String
    }
    let id: String
    let name: String
    let steps: [Step]
}
enum ScenarioStore { static var all: [Scenario] = [] }

enum TelegramRelaySettings { static var enabled = false }
