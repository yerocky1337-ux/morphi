import AppKit

// MARK: - Яндекс Музыка

/// Плейлисты и альбомы Яндекс Музыки по ссылке — для MusicImport: название, обложка,
/// треки с исполнителями и длительностью. Публичные плейлисты сервис отдаёт без входа.
enum YandexMusic {

    enum Source: Equatable {
        case userPlaylist(owner: String, kind: String)
        case playlist(uuid: String)
        case album(id: String)
        case track(id: String, album: String?)
    }

    // MARK: Ссылки

    /// Разбирает ссылку: music.yandex.ru/users/<логин>/playlists/<номер>,
    /// music.yandex.ru/playlists/<uuid>, music.yandex.ru/album/<номер>.
    static func source(from raw: String) -> Source? {
        guard let url = MusicImport.yandexURL(raw) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.count == 4, parts[0] == "users", parts[2] == "playlists", validID(parts[3]) {
            return .userPlaylist(owner: parts[1], kind: parts[3])
        }
        if parts.count == 2, parts[0] == "playlists" { return .playlist(uuid:parts[1]) }
        if parts.count == 2, validID(parts[1]) {
            if parts[0] == "album" { return .album(id:parts[1]) }
            if parts[0] == "track" { return .track(id:parts[1],album:nil) }
        }
        if parts.count == 4, parts[0] == "album", validID(parts[1]), parts[2] == "track", validID(parts[3]) {
            return .track(id:parts[3],album:parts[1])
        }
        return nil
    }

    private static func validID(_ value: String) -> Bool {
        (1...19).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func apiURL(_ source: Source) -> URL? {
        let base = "https://api.music.yandex.net"
        switch source {
        case let .userPlaylist(owner, kind): return URL(string: "\(base)/users/\(owner)/playlists/\(kind)")
        case let .playlist(uuid): return URL(string: "\(base)/playlist/\(uuid)")
        case let .track(id, _): return URL(string: "\(base)/tracks/\(id)")
        case let .album(id): return URL(string: "\(base)/albums/\(id)/with-tracks")
        }
    }

    /// Обложка нужного размера: в ответе сервиса вместо размера стоит «%%».
    static func coverURL(_ uri: String?, size: Int) -> String? {
        guard let uri, !uri.isEmpty else { return nil }
        let sized = uri.replacingOccurrences(of: "%%", with: "\(size)x\(size)")
        let address = sized.hasPrefix("https://") ? sized : "https://" + sized
        guard let url = URL(string: address), let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil,
              ["avatars.yandex.net","avatars.mds.yandex.net","avatars.yandex.ru","avatars.mds.yandex.ru",
               "avatars.fastly.mds.yandex.net","avatars.yandex-team.ru"].contains(host) else { return nil }
        return url.absoluteString
    }

    /// Та же обложка в высоком качестве: Яндекс отдаёт до 1000×1000, SoundCloud — 500×500.
    /// nil — у ссылки нет размера, увеличить нечего.
    static func bigCover(_ link: String) -> String? {
        if link.contains("avatars.yandex.net"), let range = link.range(of: #"/\d{2,4}x\d{2,4}$"#, options: .regularExpression) {
            let big = link.replacingCharacters(in: range, with: "/1000x1000")
            return big == link ? nil : big
        }
        if link.contains("-t200x200.") || link.contains("-large.") {
            return link.replacingOccurrences(of: "-t200x200.", with: "-t500x500.").replacingOccurrences(of: "-large.", with: "-t500x500.")
        }
        return nil
    }

    // MARK: Загрузка

    /// Скачивает плейлист или альбом. Блокирует — вызывать в фоне.
    static func fetch(_ source: Source) throws -> MusicImport.Playlist {
        guard let url = apiURL(source) else { throw AgentError(message: "Неверная ссылка") }
        let data = try MusicImport.load(url.absoluteString, what: "Плейлист Яндекс Музыки", fresh: true)
        if case let .track(id, album) = source {
            guard let item = parseSingle(data, id:id, album:album) else {
                throw AgentError(message:"Яндекс Музыка не вернула этот трек. Проверьте ссылку и доступ к записи.")
            }
            return MusicImport.Playlist(title:item.title,coverURL:item.coverURL,tracks:[item])
        }
        let album: Bool
        if case .album = source { album = true } else { album = false }
        guard let playlist = parse(data, album: album) else {
            throw AgentError(message: "Яндекс Музыка не вернула полный список треков. Сохранённая копия осталась без изменений.")
        }
        return playlist
    }

    // В JSON идентификаторы и количество треков встречаются и строкой, и числом.
    private static func stringOrInteger(_ value: Any?) -> String? {
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = number as? Int else { return nil }
        return String(integer)
    }

    static func parseSingle(_ data: Data, id: String, album: String?) -> MusicImport.Track? {
        guard let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              root["error"] == nil || root["error"] is NSNull else { return nil }
        let found = root["result"] as? [[String:Any]] ?? [root["result"] as? [String:Any] ?? [:]]
        guard found.count == 1, let item = found.first, stringOrInteger(item["id"]) == id else { return nil }
        return track(item, album:album)
    }

    static func track(_ item: [String:Any], album: String? = nil) -> MusicImport.Track? {
        guard let id = stringOrInteger(item["id"]), validID(id),
              let name = (item["title"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !name.isEmpty, name.count <= 1024, item["error"] == nil || item["error"] is NSNull else { return nil }
        let artists = (item["artists"] as? [[String:Any]] ?? []).compactMap { $0["name"] as? String }
        let albums = (item["albums"] as? [[String:Any]] ?? []).compactMap { stringOrInteger($0["id"]) }.filter(validID)
        let parent = album.flatMap { validID($0) && (albums.isEmpty || albums.contains($0)) ? $0 : nil } ?? albums.first
        let route = parent.map { "/album/"+$0 } ?? ""
        let version = (item["version"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let content = (item["contentWarning"] as? String)?.lowercased()
        var explicit = (item["explicit"] ?? item["isExplicit"]) as? Bool
        if content == "explicit" { explicit = true }
        if content == "clean" { explicit = false }
        let length = (item["durationMs"] as? Double ?? 0)/1000
        guard (0...86400).contains(length) else { return nil }
        return MusicImport.Track(title: name + (version.isEmpty ? "" : " (\(version))"),
            artists:artists.joined(separator:", "),duration:length,coverURL:coverURL(item["coverUri"] as? String,size:200),
            webURL:"https://music.yandex.ru\(route)/track/\(id)",
            available:item["available"] as? Bool ?? true,explicit:explicit)
    }

    /// Разбор ответа сервиса. Чистая функция — самотест проверяет её без сети.
    static func parse(_ data: Data, album: Bool) -> MusicImport.Playlist? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil || json["error"] is NSNull,
              let result = json["result"] as? [String: Any],
              result["error"] == nil || result["error"] is NSNull else { return nil }
        let title = result["title"] as? String ?? "Плейлист"
        var rawTracks: [[String: Any]] = []
        let receivedCount: Int
        if album {
            guard let volumes = result["volumes"] as? [[[String: Any]]] else { return nil }
            rawTracks = volumes.flatMap { $0 }
            receivedCount = rawTracks.count
        } else {
            guard let entries = result["tracks"] as? [[String: Any]] else { return nil }
            receivedCount = entries.count
            rawTracks = entries.compactMap { entry in
                if let track = entry["track"] as? [String: Any] { return track }
                return entry["title"] is String ? entry : nil
            }
        }
        // Неполный ответ нельзя принимать за удаление треков из источника.
        if let count = result["trackCount"] {
            guard let text = stringOrInteger(count), Int(text) == receivedCount else { return nil }
        }
        guard rawTracks.count == receivedCount else { return nil }
        let albumId = album ? stringOrInteger(result["id"]) ?? "" : ""
        let tracks = rawTracks.compactMap { track($0, album:albumId) }
        guard tracks.count == receivedCount else { return nil }
        let cover = (result["cover"] as? [String: Any])?["uri"] as? String
            ?? result["ogImage"] as? String ?? result["coverUri"] as? String
        return MusicImport.Playlist(title: title, coverURL: coverURL(cover, size: 1000), tracks: tracks)
    }

    // MARK: Обложки треков

    static func loadCover(_ link: String, completion: @escaping (NSImage?) -> Void) {
        DispatchQueue.main.async {
            MusicArtwork.shared.remote(link) { cg in
                completion(cg.map { NSImage(cgImage: $0, size: .zero) })
            }
        }
    }
}
