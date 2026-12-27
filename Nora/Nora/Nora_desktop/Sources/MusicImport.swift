import AppKit

// MARK: - Импорт музыки: Яндекс Музыка, Spotify, SoundCloud

/// Музыкальный сервис, из которого пришёл плейлист.
enum MusicService: String, CaseIterable {
    case yandex, vk, spotify, soundcloud

    var title: String {
        switch self {
        case .yandex: return "Яндекс Музыка"
        case .vk: return "VK Музыка"
        case .spotify: return "Spotify"
        case .soundcloud: return "SoundCloud"
        }
    }

    /// «из …»: «из Яндекс Музыки».
    var fromTitle: String { self == .yandex ? "Яндекс Музыки" : self == .vk ? "VK Музыки" : title }

    /// «в …»: «в Яндекс Музыке».
    var inTitle: String { self == .yandex ? "Яндекс Музыке" : self == .vk ? "VK Музыке" : title }

    /// Приложение сервиса на Mac и как открыть в нём ссылку с сайта; nil — только сайт.
    private var app: (bundleID: String, url: (String) -> URL?)? {
        switch self {
        case .yandex:
            return ("ru.yandex.desktop.music", { URL(string: $0).flatMap { URL(string: "yandexmusic:/" + $0.path) } })
        case .spotify:
            return ("com.spotify.client", { MusicImport.spotifySource($0).flatMap { URL(string: "spotify:\($0.kind):\($0.id)") } })
        case .soundcloud, .vk:
            return nil
        }
    }

    /// Открыть трек или плейлист в приложении сервиса, а если его нет — на сайте.
    func open(_ webLink: String) {
        if let app, NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil,
           let url = app.url(webLink), NSWorkspace.shared.open(url) { return }
        if let web = URL(string: webLink) { NSWorkspace.shared.open(web) }
    }

    /// Поиск трека в сервисе — чтобы перенести его туда.
    func searchURL(_ query: String) -> URL? {
        // «/» в названии (AC/DC) не должен делить адрес на части.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "/&?=+#")
        let text = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        switch self {
        case .yandex: return URL(string: "https://music.yandex.ru/search?text=\(text)")
        case .vk: return URL(string: "https://vk.com/music?q=\(text)")
        case .spotify: return URL(string: "https://open.spotify.com/search/\(text)")
        case .soundcloud: return URL(string: "https://soundcloud.com/search/sounds?q=\(text)")
        }
    }

    /// Куда вставить список треков для переноса; nil — сервис списков со стороны не принимает.
    var importPage: URL? { self == .yandex ? URL(string: "https://music.yandex.ru/import") : nil }
}

/// Плейлисты, альбомы и треки по ссылке из музыкальных сервисов — в одном виде.
/// Звук остаётся в самих сервисах: «слушать» открывает трек в приложении или на сайте.
enum MusicImport {

    struct Track {
        let title: String
        let artists: String
        let duration: Double
        let coverURL: String?
        /// Ссылка на трек в сервисе — она же «путь» трека в плейлисте Норы.
        let webURL: String
        let available: Bool
        var explicit: Bool?
    }

    struct Playlist {
        let title: String
        let coverURL: String?
        let tracks: [Track]
        /// Если сервис отдал не всё — что сказать человеку.
        var note: String?
    }

    // MARK: Ссылки

    /// Сервис по ссылке: плейлисты, альбомы, треки и профили (у Яндекса — любая страница music.yandex).
    static func service(for raw: String) -> MusicService? {
        if yandexURL(raw) != nil { return .yandex }
        if VKMusic.canonical(raw) != nil { return .vk }
        if spotifySource(raw) != nil { return .spotify }
        if soundCloudLink(raw) != nil { return .soundcloud }
        return nil
    }

    /// Ссылка без мусора: одна и та же для любой копии «Поделиться» (без ?si=, utm и intl-xx) —
    /// по ней узнаём уже импортированный плейлист.
    static func canonical(_ raw: String) -> String {
        if let source = spotifySource(raw) { return "https://open.spotify.com/\(source.kind)/\(source.id)" }
        if let link = soundCloudLink(raw) { return link.absoluteString }
        if let link = yandexURL(raw) {
            if case let .track(id, _) = YandexMusic.source(from: raw) { return "https://music.yandex.ru/track/" + id }
            return "https://music.yandex.ru/" + link.path.split(separator:"/").joined(separator:"/")
        }
        if let link = VKMusic.canonical(raw) { return link }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Что скачать по ссылке: профиль Яндекс Музыки — все его открытые плейлисты, иначе — она сама.
    static func links(for raw: String) throws -> [String] {
        guard let login = yandexProfile(raw) else { return [canonical(raw)] }
        return try yandexProfilePlaylists(login)
    }

    /// Адрес из текста: без пробелов по краям и с https://, если его не написали.
    static func url(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: text.hasPrefix("http") ? text : "https://" + text)
    }

    private static let musicHosts: Set<String> = [
        "music.yandex.ru", "music.yandex.com", "music.yandex.kz", "music.yandex.by", "music.yandex.uz",
        "music.yandex.az", "music.yandex.am", "music.yandex.kg", "music.yandex.tj", "music.ya.ru"
    ]

    static func yandexURL(_ raw: String) -> URL? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.utf8.count <= 4096, !input.contains("\\"),
              input.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let parts = URLComponents(string: input.contains("://") ? input : "https://"+input),
              parts.scheme?.lowercased() == "https" || parts.scheme?.lowercased() == "http",
              parts.user == nil, parts.password == nil, parts.port == nil,
              var host = parts.percentEncodedHost?.lowercased() else { return nil }
        if host.hasPrefix("m.") { host.removeFirst(2) }
        guard musicHosts.contains(host), !parts.percentEncodedPath.contains("%"),
              !parts.path.contains("//"), parts.path.utf8.count <= 512,
              parts.path.split(separator:"/").allSatisfy({
                  $0 != "." && $0 != ".." && $0.utf8.count <= 150 &&
                  $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
                      $0 == 45 || $0 == 46 || $0 == 95 || $0 == 64 }
              }) else { return nil }
        return URL(string:"https://music.yandex.ru"+parts.path)
    }

    /// Профиль Яндекс Музыки: music.yandex.ru/users/<логин> или …/users/<логин>/playlists — все его плейлисты.
    static func yandexProfile(_ raw: String) -> String? {
        guard let url = yandexURL(raw) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "users" else { return nil }
        if parts.count == 2 || (parts.count == 3 && parts[2] == "playlists") { return parts[1] }
        return nil
    }

    /// Spotify: open.spotify.com/(intl-xx/)playlist|album|track/<id> или spotify:playlist:<id>.
    static func spotifySource(_ raw: String) -> (kind: String, id: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let kinds = ["playlist", "album", "track"]
        if text.hasPrefix("spotify:") {
            let parts = text.split(separator: ":").map(String.init)
            guard parts.count == 3, kinds.contains(parts[1]) else { return nil }
            return (parts[1], parts[2])
        }
        guard let url = url(text), url.host?.lowercased() == "open.spotify.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init).filter { !$0.hasPrefix("intl-") }
        guard parts.count >= 2, kinds.contains(parts[0]), !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    /// SoundCloud: soundcloud.com/<автор>/sets/<плейлист>, soundcloud.com/<автор>/<трек> или короткая on.soundcloud.com.
    static func soundCloudLink(_ raw: String) -> URL? {
        guard let url = url(raw), let host = url.host?.lowercased() else { return nil }
        if host == "on.soundcloud.com" { return url }
        guard host == "soundcloud.com" || host == "m.soundcloud.com" || host == "www.soundcloud.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        return URL(string: "https://soundcloud.com/" + parts.joined(separator: "/"))
    }

    // MARK: Загрузка

    /// Скачивает плейлист, альбом или трек. Блокирует — вызывать в фоне.
    static func fetch(_ link: String) throws -> Playlist {
        switch service(for: link) {
        case .yandex:
            guard let source = YandexMusic.source(from: link) else {
                throw AgentError(message: "Нужна ссылка на трек, плейлист, альбом или профиль Яндекс Музыки")
            }
            return try YandexMusic.fetch(source)
        case .vk: return importedVK(try VKMusic.fetch(link))
        case .spotify: return try fetchSpotify(link)
        case .soundcloud: return try fetchSoundCloud(link)
        case nil: throw AgentError(message: "Вставьте ссылку из Яндекс Музыки, VK Музыки, Spotify или SoundCloud")
        }
    }

    static func importedVK(_ list: VKMusic.Playlist) -> Playlist {
        Playlist(title:list.title,coverURL:list.coverURL,tracks:list.tracks.map {
            Track(title:$0.title,artists:$0.artist,duration:$0.duration,coverURL:$0.coverURL,
                  webURL:$0.webURL,available:true,explicit:$0.explicit)
        })
    }

    /// Все публичные плейлисты профиля Яндекс Музыки (и «Мне нравится», если он открыт) — ссылками.
    static func yandexProfilePlaylists(_ login: String) throws -> [String] {
        let safe = login.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? login
        let data = try load("https://api.music.yandex.net/users/\(safe)/playlists/list", what: "Профиль «\(login)»", fresh: true)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil || json["error"] is NSNull,
              let list = json["result"] as? [[String: Any]] else {
            throw AgentError(message: "Не получилось прочитать профиль Яндекс Музыки")
        }
        // «Мне нравится» — плейлист номер 3; в общем списке его нет. Закрыт — просто не загрузится.
        var kinds = ["3"], seen: Set<String> = ["3"]
        for item in list {
            guard let kind = item["kind"].map({ "\($0)" }), (1...19).contains(kind.utf8.count),
                  kind.utf8.allSatisfy({ (48...57).contains($0) }), seen.insert(kind).inserted else { continue }
            kinds.append(kind)
        }
        return kinds.map { "https://music.yandex.ru/users/\(login)/playlists/\($0)" }
    }

    // MARK: Spotify

    /// Открытые плейлисты Spotify отдаёт без входа на странице встраивания:
    /// название, обложка и треки (у больших плейлистов — первые 100).
    private static func fetchSpotify(_ link: String) throws -> Playlist {
        guard let source = spotifySource(link) else { throw AgentError(message: "Неверная ссылка Spotify") }
        let data = try load("https://open.spotify.com/embed/\(source.kind)/\(source.id)", what: "Плейлист Spotify")
        guard let playlist = parseSpotify(data) else {
            throw AgentError(message: "Не получилось разобрать страницу Spotify")
        }
        return playlist
    }

    /// Разбор страницы встраивания. Чистая функция — самотест проверяет её без сети.
    static func parseSpotify(_ data: Data) -> Playlist? {
        guard let html = String(data: data, encoding: .utf8),
              let start = html.range(of: #"<script id="__NEXT_DATA__" type="application/json">"#),
              let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8)),
              let root = json as? [String: Any],
              let props = root["props"] as? [String: Any], let page = props["pageProps"] as? [String: Any],
              let state = page["state"] as? [String: Any], let info = state["data"] as? [String: Any],
              let entity = info["entity"] as? [String: Any] else { return nil }
        let title = entity["name"] as? String ?? entity["title"] as? String ?? "Плейлист"
        // У плейлистов обложка в coverArt, у альбомов и треков — в visualIdentity (самая большая — первая).
        let cover = ((entity["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])?.first?["url"] as? String
            ?? ((entity["visualIdentity"] as? [String: Any])?["image"] as? [[String: Any]])?.first?["url"] as? String
        var raw = entity["trackList"] as? [[String: Any]] ?? []
        // Ссылка на один трек: он сам и есть «плейлист» из одного трека.
        if raw.isEmpty, entity["type"] as? String == "track" {
            let artists = (entity["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            raw = [["uri": entity["uri"] ?? "", "title": title, "subtitle": artists.joined(separator: ", "),
                    "duration": entity["duration"] ?? 0, "isPlayable": entity["isPlayable"] ?? true,
                    "isExplicit": entity["isExplicit"] ?? entity["explicit"] ?? NSNull()]]
        }
        let tracks: [Track] = raw.compactMap { item in
            guard let name = item["title"] as? String, let uri = item["uri"] as? String,
                  let id = uri.split(separator: ":").last else { return nil }
            // Исполнители приходят через неразрывный пробел после запятой.
            let artists = (item["subtitle"] as? String ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
            return Track(title: name, artists: artists, duration: (item["duration"] as? Double ?? 0) / 1000,
                         coverURL: nil, webURL: "https://open.spotify.com/track/\(id)",
                         available: item["isPlayable"] as? Bool ?? true,
                         explicit: (item["isExplicit"] ?? item["explicit"]) as? Bool)
        }
        guard !tracks.isEmpty else { return nil }
        return Playlist(title: title, coverURL: cover, tracks: tracks)
    }

    // MARK: SoundCloud

    /// С ключом SoundCloud API — весь плейлист через официальный API.
    /// Без ключа — то, что SoundCloud показывает на открытой странице (первые 5 треков).
    private static func fetchSoundCloud(_ link: String) throws -> Playlist {
        guard let address = soundCloudLink(link) else { throw AgentError(message: "Неверная ссылка SoundCloud") }
        // С ключом — официальный API; не вышло — страница, и человек узнаёт, почему не всё.
        var keyProblem: String?
        if let credentials = soundCloudCredentials {
            do { return try fetchSoundCloudAPI(address, credentials) } catch { keyProblem = error.localizedDescription }
        }
        let data = try load(address.absoluteString, what: "Плейлист SoundCloud")
        guard var playlist = parseSoundCloudPage(data) else {
            throw AgentError(message: keyProblem ?? "Не получилось разобрать страницу SoundCloud")
        }
        if let note = playlist.note {
            playlist.note = note + (keyProblem.map { ". Ключ SoundCloud не сработал: \($0)" }
                ?? ". Чтобы забрать весь плейлист, вставьте ключ SoundCloud API в «Ключи»")
        }
        return playlist
    }

    /// Разбор открытой страницы SoundCloud. Чистая функция — самотест проверяет её без сети.
    static func parseSoundCloudPage(_ data: Data) -> Playlist? {
        guard let html = String(data: data, encoding: .utf8),
              let start = html.range(of: "window.__sc_hydration = "),
              let end = html.range(of: ";</script>", range: start.upperBound..<html.endIndex),
              let blocks = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8))
                as? [[String: Any]] else { return nil }
        for block in blocks {
            guard let kind = block["hydratable"] as? String, let item = block["data"] as? [String: Any] else { continue }
            guard kind == "playlist" || kind == "sound", var playlist = soundCloudPlaylist(item) else { continue }
            let total = item["track_count"] as? Int ?? playlist.tracks.count
            if playlist.tracks.count < total {
                playlist.note = "SoundCloud без входа показал \(playlist.tracks.count) из \(total) треков"
            }
            return playlist
        }
        return nil
    }

    /// Плейлист или трек SoundCloud (со страницы или из API) — в виде плейлиста. Трек — плейлист из одного.
    private static func soundCloudPlaylist(_ item: [String: Any]) -> Playlist? {
        if item["tracks"] == nil, let track = soundCloudTrack(item) {
            return Playlist(title: track.title, coverURL: bigArtwork(track.coverURL), tracks: [track])
        }
        let tracks = (item["tracks"] as? [[String: Any]] ?? []).compactMap(soundCloudTrack)
        guard !tracks.isEmpty else { return nil }
        return Playlist(title: item["title"] as? String ?? "Плейлист",
                        coverURL: bigArtwork(item["artwork_url"] as? String ?? tracks.first?.coverURL), tracks: tracks)
    }

    private static func soundCloudTrack(_ item: [String: Any]) -> Track? {
        guard let title = item["title"] as? String, let link = item["permalink_url"] as? String else { return nil }
        let artist = (item["publisher_metadata"] as? [String: Any])?["artist"] as? String
            ?? (item["user"] as? [String: Any])?["username"] as? String ?? ""
        let art = (item["artwork_url"] as? String) ?? ((item["user"] as? [String: Any])?["avatar_url"] as? String)
        return Track(title: title, artists: artist, duration: (item["duration"] as? Double ?? 0) / 1000,
                     coverURL: art?.replacingOccurrences(of: "-large.", with: "-t200x200."), webURL: link,
                     available: (item["policy"] as? String) != "BLOCK",
                     explicit: (item["publisher_metadata"] as? [String:Any])?["explicit"] as? Bool)
    }

    private static func bigArtwork(_ link: String?) -> String? {
        link?.replacingOccurrences(of: "-large.", with: "-t500x500.").replacingOccurrences(of: "-t200x200.", with: "-t500x500.")
    }

    /// Ключ SoundCloud API из «Ключей»: «client_id:client_secret» вашего приложения на soundcloud.com/you/apps.
    /// Хранится отдельно от ключей API: это не Bearer-ключ, а пара для входа приложения.
    private static let soundCloudStore = KeychainStore(service: "Nora Desktop · SoundCloud")

    static var soundCloudCredentials: (id: String, secret: String)? {
        // 0.1.38–0.1.39 клали ключ в «Ключи» как API «SoundCloud» — читаем и его.
        let legacy = ApiKeyStore.all.first { $0.baseURL == "https://api.soundcloud.com" }.flatMap { ApiKeyStore.secret($0.id) }
        return (soundCloudStore.get("key") ?? legacy).flatMap(soundCloudKey)
    }

    static func saveSoundCloudKey(_ key: String) {
        soundCloudStore.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "key")
    }

    /// «client_id:client_secret» → две части.
    static func soundCloudKey(_ key: String) -> (id: String, secret: String)? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// Токен живёт около часа — не просим новый на каждый плейлист (SoundCloud ограничивает выдачу).
    private static var cachedToken: (key: String, value: String, expires: Date)?
    private static let tokenLock = NSLock()

    /// Запрос токена по ключу (официальный вход приложения, client credentials).
    static func soundCloudTokenRequest(id: String, secret: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://secure.soundcloud.com/oauth/token")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Basic " + Data("\(id):\(secret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("grant_type=client_credentials".utf8)
        return request
    }

    private static func soundCloudToken(_ credentials: (id: String, secret: String)) throws -> String {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        if let cached = cachedToken, cached.key == credentials.id, cached.expires > Date() { return cached.value }
        let (data, status) = try perform(soundCloudTokenRequest(id: credentials.id, secret: credentials.secret))
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let token = json?["access_token"] as? String else {
            throw AgentError(message: status == 401 ? "SoundCloud не принял ключ" : "SoundCloud ответил \(status)")
        }
        let lifetime = json?["expires_in"] as? Double ?? 3600
        cachedToken = (credentials.id, token, Date().addingTimeInterval(lifetime - 60))
        return token
    }

    private static func fetchSoundCloudAPI(_ address: URL, _ credentials: (id: String, secret: String)) throws -> Playlist {
        let token = try soundCloudToken(credentials)
        let target = address.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try load("https://api.soundcloud.com/resolve?url=\(target)", what: "Плейлист SoundCloud",
                            headers: ["Authorization": "OAuth \(token)", "Accept": "application/json"])
        guard let item = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let playlist = soundCloudPlaylist(item) else {
            throw AgentError(message: "в ответе API нет треков")
        }
        return playlist
    }

    // MARK: Сеть

    /// GET с понятными ошибками: what — что ищем («Плейлист Spotify»), для текста про 404 и закрытый доступ.
    /// Блокирует — вызывать в фоне.
    static func load(_ link: String, what: String, headers: [String: String] = [:],
                     fresh: Bool = false) throws -> Data {
        guard let url = URL(string: link) else { throw AgentError(message: "Неверная ссылка") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        if fresh {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }
        request.setValue("Mozilla/5.0 (Macintosh) Nora/1.0", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, status) = try perform(request)
        switch status {
        case 206 where fresh: throw AgentError(message: "Сервис вернул неполные данные. Попробуйте позже")
        case 200..<300: return data
        case 404: throw AgentError(message: "\(what) не найден")
        case 401, 403: throw AgentError(message: "\(what) закрыт. Сделайте его открытым")
        case 429: throw AgentError(message: "Сервис просит подождать. Попробуйте через минуту")
        default: throw AgentError(message: "Сервис ответил \(status). Попробуйте позже")
        }
    }

    private static func perform(_ request: URLRequest) throws -> (Data, Int) {
        var received: Data?
        var status = 0
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            received = error == nil ? data : nil
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            done.signal()
        }.resume()
        guard done.wait(timeout: .now()+30) == .success else { throw AgentError(message: "Сервис не ответил за 30 секунд.") }
        guard let data = received else { throw AgentError(message: "Сервис не ответил. Проверьте интернет") }
        return (data, status)
    }

    // MARK: Дата выхода

    /// Дата выхода трека и альбом (если сервис их знает). Блокирует — вызывать в фоне.
    static func release(of link: String) -> (date: String, album: String?)? {
        switch service(for: link) {
        case .yandex:
            guard let url = yandexURL(link), let id = url.pathComponents.last, url.path.contains("/track/"),
                  let data = try? load("https://api.music.yandex.net/tracks/\(id)", what: "Трек"),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let album = ((json["result"] as? [[String: Any]])?.first?["albums"] as? [[String: Any]])?.first
            else { return nil }
            let title = album["title"] as? String
            if let iso = album["releaseDate"] as? String, let date = readableDate(iso) { return (date, title) }
            return (album["year"] as? Int).map { ("\($0) год", title) }
        case .spotify:
            guard let source = spotifySource(link),
                  let data = try? load("https://open.spotify.com/embed/\(source.kind)/\(source.id)", what: "Трек"),
                  let html = String(data: data, encoding: .utf8),
                  let range = html.range(of: #""isoString":"([^"]+)""#, options: .regularExpression)
            else { return nil }
            let iso = html[range].replacingOccurrences(of: #""isoString":""#, with: "").dropLast()
            return readableDate(String(iso)).map { ($0, nil) }
        case .soundcloud:
            guard let address = soundCloudLink(link), let data = try? load(address.absoluteString, what: "Трек"),
                  let html = String(data: data, encoding: .utf8),
                  let range = html.range(of: #""(release_date|display_date)":"([^"]+)""#, options: .regularExpression)
            else { return nil }
            let iso = html[range].split(separator: ":", maxSplits: 1).last.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) } ?? ""
            return readableDate(iso).map { ($0, nil) }
        case .vk, nil:
            return nil
        }
    }

    /// «2026-07-24T00:00:00+03:00» → «24 июля 2026».
    static func readableDate(_ iso: String) -> String? {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "ru_RU")
        format.dateFormat = "d MMMM yyyy"
        return format.string(from: date)
    }

    // MARK: Переносить

    /// Список «Исполнитель — Название» по строке: его понимают импорт Яндекс Музыки и сервисы переноса.
    static func textList(_ tracks: [Monitor.PlaylistTrack]) -> String {
        tracks.map { track in
            let artist = track.artist ?? ""
            return artist.isEmpty ? track.displayName : "\(artist) — \(track.displayName)"
        }.joined(separator: "\n")
    }
}
