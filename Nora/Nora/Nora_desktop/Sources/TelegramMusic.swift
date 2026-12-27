import Foundation
import CryptoKit

enum TelegramMusic {
    typealias Button = (title: String, command: String)
    private static let pageSize = 8

    private static func safeID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && !id.contains(where: { $0.isWhitespace || $0.isNewline })
    }

    static func fingerprint(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func menu(category: String, page: Int = 0) -> (text: String, rows: [[Button]])? {
        let parts = category.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let type = parts.first else { return nil }
        let back: [Button] = [("‹ Музыка", "/menu_music")]
        if type == "playlists", parts.count == 1 {
            let playlists = Monitor.shared.playlists.filter { safeID($0.id) }
            guard !playlists.isEmpty else { return ("Плейлистов пока нет.", [back]) }
            let last = (playlists.count - 1) / pageSize
            let current = min(max(page, 0), last)
            let start = current * pageSize
            let end = min(start + pageSize, playlists.count)
            var rows: [[Button]] = playlists[start..<end].map { playlist in
                [("▶ " + String(playlist.name.prefix(44)), "/playlist \(playlist.id)"),
                 ("Треки", "/tracks \(playlist.id) 0")]
            }
            var navigation: [Button] = []
            if current > 0 { navigation.append(("‹ Назад", "/playlists \(current - 1)")) }
            if current < last { navigation.append(("Далее ›", "/playlists \(current + 1)")) }
            if !navigation.isEmpty { rows.append(navigation) }
            rows.append(back)
            return ("🎵 Плейлисты · страница \(current + 1) из \(last + 1)\nВыберите плейлист или откройте список треков.", rows)
        }
        if type == "tracks", parts.count == 2, safeID(parts[1]) {
            let id = parts[1]
            guard let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else {
                return ("Плейлист не найден. Обновите список.", [[("‹ Плейлисты", "/playlists 0")], back])
            }
            guard !playlist.tracks.isEmpty else {
                return ("В плейлисте «\(String(playlist.name.prefix(120)))» нет треков.", [[("‹ Плейлисты", "/playlists 0")], back])
            }
            let last = (playlist.tracks.count - 1) / pageSize
            let current = min(max(page, 0), last)
            let start = current * pageSize
            let end = min(start + pageSize, playlist.tracks.count)
            var rows: [[Button]] = (start..<end).map { index in
                let track = playlist.tracks[index]
                return [("▶ " + String(track.displayName.prefix(48)), "/track \(id) \(index) \(fingerprint(track.path))")]
            }
            var navigation: [Button] = []
            if current > 0 { navigation.append(("‹ Назад", "/tracks \(id) \(current - 1)")) }
            if current < last { navigation.append(("Далее ›", "/tracks \(id) \(current + 1)")) }
            if !navigation.isEmpty { rows.append(navigation) }
            rows.append([("‹ Плейлисты", "/playlists 0")])
            rows.append(back)
            return ("🎵 \(String(playlist.name.prefix(120))) · страница \(current + 1) из \(last + 1)\nВыберите трек.", rows)
        }
        return nil
    }

    static func tracks(playlistID: String, page: Int = 0) -> (text: String, rows: [[Button]])? {
        guard safeID(playlistID) else { return nil }
        return menu(category: "tracks " + playlistID, page: page)
    }

    static func response(command: String) -> String? {
        let parts = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let action = parts.first?.lowercased() else { return nil }
        let monitor = Monitor.shared
        switch action {
        case "/playlist":
            guard parts.count == 2, safeID(parts[1]) else { return "Выберите плейлист в меню /playlists." }
            guard let index = monitor.playlists.firstIndex(where: { $0.id == parts[1] }) else { return "Плейлист не найден. Обновите /playlists." }
            guard !monitor.playlists[index].tracks.isEmpty else { return "В этом плейлисте нет треков." }
            return String(monitor.playPlaylist(at: index, startingAt: 0).prefix(1000))
        case "/track":
            guard parts.count == 4, safeID(parts[1]), let track = Int(parts[2]), track >= 0,
                  parts[3].count == 16 else { return "Кнопка трека неверна. Обновите /playlists." }
            guard let index = monitor.playlists.firstIndex(where: { $0.id == parts[1] }),
                  monitor.playlists[index].tracks.indices.contains(track),
                  fingerprint(monitor.playlists[index].tracks[track].path) == parts[3] else {
                return "Список треков изменился. Откройте плейлист заново."
            }
            return String(monitor.playPlaylist(at: index, startingAt: track).prefix(1000))
        case "/seek":
            guard parts.count == 2, let seconds = Int(parts[1]), seconds >= 0 else { return "Укажите позицию в секундах: /seek 60" }
            guard monitor.currentTrackPath != nil, monitor.nowPlayingSource != nil,
                  monitor.trackDuration.isFinite, monitor.trackDuration > 1 else {
                return "Перемотка доступна для открытого в Норе трека с известной длительностью."
            }
            guard Double(seconds) <= monitor.trackDuration else { return "Позиция больше длительности трека." }
            monitor.seek(to: Double(seconds))
            return "Запрошена перемотка на \(seconds) с."
        default: return nil
        }
    }
}
