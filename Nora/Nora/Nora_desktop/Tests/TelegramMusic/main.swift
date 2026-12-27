import Foundation

final class Monitor {
    struct Track { let path: String; let displayName: String }
    struct Playlist { let id: String; let name: String; var tracks: [Track] }
    static let shared = Monitor()
    var playlists: [Playlist] = []
    var currentTrackPath: String?
    var nowPlayingSource: String?
    var trackDuration: Double = 0
    var calls: [(Int, Int)] = []
    var seeks: [Double] = []
    func playPlaylist(at index: Int, startingAt start: Int = 0) -> String {
        calls.append((index, start))
        return "Запущено"
    }
    func seek(to seconds: Double) { seeks.append(seconds) }
}
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
let monitor = Monitor.shared
check(TelegramMusic.menu(category: "playlists")!.text.contains("нет"), "empty list")
let tracks = (0..<18).map { Monitor.Track(path: "/private/track-\($0)", displayName: "Трек \($0)") }
monitor.playlists = (0..<10).map { Monitor.Playlist(id: "list-\($0)", name: "Плейлист \($0)", tracks: tracks) }
let first = TelegramMusic.menu(category: "playlists", page: 0)!
check(first.rows.count == 10 && first.text.contains("1 из 2"), "playlist page 1")
check(first.rows[0][0].command == "/playlist list-0" && first.rows[0][1].command == "/tracks list-0 0", "playlist buttons")
let last = TelegramMusic.menu(category: "playlists", page: Int.max)!
check(last.text.contains("2 из 2") && last.rows.count == 4, "page clamping")
check(TelegramMusic.menu(category: "unknown") == nil, "unknown menu")
check(TelegramMusic.tracks(playlistID: "bad id") == nil, "invalid ID")
let page = TelegramMusic.tracks(playlistID: "list-0", page: 1)!
check(page.text.contains("2 из 3"), "track page")
let command = page.rows[0][0].command
check(command.hasPrefix("/track list-0 8 ") && !command.contains("/private"), "track token does not expose path")
check(TelegramMusic.response(command: command) == "Запущено", "valid track")
check(monitor.calls.count == 1 && monitor.calls[0] == (0, 8), "requested track selected")
monitor.playlists[0].tracks.swapAt(8, 9)
check(TelegramMusic.response(command: command)!.contains("изменился"), "stale track must be rejected")
check(monitor.calls.count == 1, "stale track must not play")
monitor.playlists.swapAt(0, 9)
check(TelegramMusic.response(command: "/playlist list-0") == "Запущено", "playlist ID resolves after reorder")
check(monitor.calls.last! == (9, 0), "playlist resolved by ID")
for input in ["/track list-0 -1 1234567890123456", "/track list-0 999 1234567890123456", "/playlist missing", "/playlist list-0 extra", "/seek -1", "/seek nan"] {
    check(TelegramMusic.response(command: input) != nil, "invalid command response")
}
check(monitor.calls.count == 2 && monitor.seeks.isEmpty, "invalid command made no operation")
monitor.currentTrackPath = "/private/track-0"
monitor.nowPlayingSource = "Nora"
monitor.trackDuration = 180
check(TelegramMusic.response(command: "/seek 181")!.contains("больше"), "seek bound")
check(TelegramMusic.response(command: "/seek 180")!.contains("Запрошена"), "seek at duration")
check(monitor.seeks == [180], "seek action")
monitor.currentTrackPath = nil
check(TelegramMusic.response(command: "/seek 5")!.contains("доступна"), "external source not assumed seekable")
check(monitor.seeks.count == 1, "unsupported seek made no operation")
print("TelegramMusic checks passed")
