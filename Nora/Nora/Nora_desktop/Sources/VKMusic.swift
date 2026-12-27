import Foundation

/// Imports only public song metadata. Never sends a VK login, share key or cookies.
enum VKMusic {
    struct Playlist: Equatable, Sendable {
        let title: String
        let coverURL: String?
        let tracks: [Track]
    }

    struct Track: Equatable, Sendable {
        let title: String
        let artist: String
        let duration: Double
        let coverURL: String?
        let webURL: String
        let explicit: Bool?
    }

    enum Issue: LocalizedError {
        case invalidLink, unavailable, incomplete, size, timeout, network

        var errorDescription: String? {
            switch self {
            case .invalidLink: return "Скопируйте ссылку на трек или плейлист из VK Музыки."
            case .unavailable: return "VK не открыл треки без входа. Проверьте доступ к плейлисту или откройте ссылку в VK."
            case .incomplete: return "VK показал не все данные о треках. Сохранённый плейлист остался без изменений."
            case .size: return "Страница VK слишком большая. Попробуйте импортировать плейлист поменьше."
            case .timeout: return "VK не ответил вовремя. Повторите попытку позже."
            case .network: return "Не удалось подключиться к VK. Проверьте сеть и повторите попытку."
            }
        }
    }

    private static let maxBytes = 8 * 1024 * 1024
    private static let maxTracks = 10000
    private static let hosts: Set<String> = ["vk.com", "www.vk.com", "m.vk.com", "vk.ru", "www.vk.ru", "m.vk.ru"]

    /// Old audio links and the new Music pages use the same owner_id and media_id.
    /// Build a fresh URL from those two numbers, including for shared links with a key in the path.
    static func canonical(_ raw: String) -> String? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.utf8.count <= 4096, !input.contains("\\"),
              input.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)) == nil,
              let parts = URLComponents(string: input.contains("://") ? input : "https://" + input),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.percentEncodedHost?.lowercased(), hosts.contains(host),
              !parts.percentEncodedPath.contains("%") else { return nil }
        var path = parts.percentEncodedPath
        if path.hasSuffix("/") { path.removeLast() }
        let items = parts.queryItems ?? []
        let z = items.filter { $0.name.lowercased() == "z" }
        if !z.isEmpty {
            guard z.count == 1, let target = z[0].value, target.hasPrefix("audio"),
                  path == "/music" || path == "/audio" || path.range(of: #"^/audios-?[0-9]{1,18}\z"#, options: .regularExpression) != nil
            else { return nil }
            path = "/" + target
        }
        let prefixes = ["/music/playlist/", "/audio_playlist", "/music/album/", "/music/track/", "/audio"]
        guard let prefix = prefixes.first(where: { path.hasPrefix($0) }) else { return nil }
        let id = String(path.dropFirst(prefix.count))
        guard id.range(of: #"^-?[1-9][0-9]{0,17}_[1-9][0-9]{0,17}(?:_[A-Za-z0-9-]{1,128})?\z"#,
                       options: .regularExpression) != nil else { return nil }
        let route = prefix == "/audio" || prefix == "/music/track/" ? "/audio" : "/music/playlist/"
        return "https://vk.com" + route + id.split(separator: "_").prefix(2).joined(separator: "_")
    }

    private static func linked(_ raw: Any?) -> String? {
        guard let link = raw as? String else { return nil }
        return canonical(link.hasPrefix("/") ? "https://vk.com" + link : link)
    }

    private static func cover(_ raw: Any?) -> String? {
        let value = (raw as? [String: Any])?["url"] ?? raw
        guard let text = value as? String, text.utf8.count <= 2048, !text.contains("\\"),
              var parts = URLComponents(string: text.hasPrefix("//") ? "https:" + text : text),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.percentEncodedHost?.lowercased(),
              ["userapi.com", "vkuserphoto.ru", "vkcdn.ru", "vk-cdn.net"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
                || (hosts.contains(host) && parts.path.hasPrefix("/images/")),
              parts.percentEncodedPath.range(of: #"^/[a-zA-Z0-9_./~-]+\.(?:jpe?g|png|webp|avif)\z"#,
                                            options: [.regularExpression, .caseInsensitive]) != nil,
              !parts.path.split(separator: "/").contains("..") else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url?.absoluteString
    }

    // MARK: - Shared validation for published metadata and visible WebKit rows

    private static func text(_ raw: Any?) -> String? {
        guard let value = raw as? String, value.utf8.count <= 2048 else { return nil }
        let trimmed = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !trimmed.isEmpty, trimmed.count <= 300,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              !trimmed.contains("://") else { return nil }
        return trimmed
    }

    private static func count(_ value: Any?) -> Int? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n as? Int }
        if let s = value as? String, s.count <= 8 { return Int(s) }
        return nil
    }

    private static func duration(_ raw: Any?) throws -> Double {
        guard let raw, !(raw is NSNull) else { return 0 }
        if let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
           (0...86400).contains(value.doubleValue) { return value.doubleValue }
        guard let value = text(raw), value.count <= 24 else { throw Issue.incomplete }
        if let seconds = Double(value), (0...86400).contains(seconds) { return seconds }
        let parts: [Double]
        if value.hasPrefix("PT") {
            let pattern = #"^PT(?:([0-9]{1,2})H)?(?:([0-9]{1,4})M)?(?:([0-9]{1,5}(?:\.[0-9]+)?)S)?\z"#
            guard value.count > 2, let match = try NSRegularExpression(pattern: pattern)
                .firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { throw Issue.incomplete }
            parts = (1...3).map { index in
                guard let range = Range(match.range(at: index), in: value) else { return 0 }
                return Double(value[range]) ?? 0
            }
        } else {
            guard value.range(of: #"^(?:[0-9]{1,2}:)?[0-9]{1,3}:[0-5][0-9]\z"#, options: .regularExpression) != nil
            else { throw Issue.incomplete }
            parts = value.split(separator: ":").compactMap { Double($0) }
            if parts.count == 3 && parts[1] >= 60 { throw Issue.incomplete }
        }
        let seconds = parts.reduce(0) { $0 * 60 + $1 }
        guard seconds <= 86400 else { throw Issue.incomplete }
        return seconds
    }

    private static func flag(_ raw: Any?) -> Bool? {
        if let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() { return value.boolValue }
        switch text(raw)?.lowercased() {
        case "e", "explicit", "18+", "true": return true
        case "clean", "false": return false
        default: return nil
        }
    }

    /// The script only returns rendered labels and public links. Never infer a track by artist/title
    /// and never turn a partial selection of rows into a replacement playlist.
    static func parseVisible(_ payload: [String: Any], source: String) throws -> Playlist {
        guard let source = canonical(source), let page = payload["page"] as? String, canonical(page) == source,
              let rows = payload["rows"] as? [[String: Any]] else { throw Issue.unavailable }
        return try parseVisibleRows(rows, source: source, title: payload["title"] as? String,
                                    coverURL: payload["coverURL"] as? String, expectedCount: count(payload["count"]))
    }

    static func parseVisibleRows(_ rows: [[String: Any]], source: String, title: String? = nil,
                                 coverURL: String? = nil, expectedCount: Int? = nil) throws -> Playlist {
        guard let source = canonical(source) else { throw Issue.invalidLink }
        let single = source.hasPrefix("https://vk.com/audio")
        guard !rows.isEmpty else { throw Issue.unavailable }
        guard rows.count <= maxTracks else { throw Issue.size }
        guard single ? rows.count == 1 : (expectedCount == rows.count && text(title) != nil) else { throw Issue.incomplete }
        var seen = Set<String>()
        let tracks: [Track] = try rows.map { row in
            let raw = (row["webURL"] as? String) ?? (row["url"] as? String) ?? (row["id"] as? String).map { "/audio" + $0 }
            guard let url = linked(raw), url.hasPrefix("https://vk.com/audio"), !single || url == source,
                  seen.insert(url).inserted, let name = text(row["title"]), let artist = text(row["artist"])
            else { throw Issue.incomplete }
            return Track(title: name, artist: artist, duration: try duration(row["duration"]),
                         coverURL: cover(row["coverURL"]) ?? (single ? cover(coverURL) : nil),
                         webURL: url, explicit: flag(row["explicit"]))
        }
        return Playlist(title: single ? tracks[0].title : text(title) ?? tracks[0].title,
                        coverURL: cover(coverURL) ?? tracks[0].coverURL, tracks: tracks)
    }

    // MARK: - Public structured data and Open Graph music tags

    private static func artist(_ value: Any?) -> String? {
        if let artist = text(value) { return artist }
        if let person = value as? [String: Any] { return text(person["name"]) }
        guard let list = value as? [Any], list.count <= 30 else { return nil }
        let names = list.compactMap { text(($0 as? [String:Any])?["name"] ?? $0) }
        return names.count == list.count ? text(names.joined(separator:", ")) : nil
    }

    private static func meta(_ html: String) throws -> [String: String] {
        let tags = try NSRegularExpression(pattern: #"<meta\s+([^>]{1,8192})>"#, options:.caseInsensitive)
        let attrs = try NSRegularExpression(pattern: #"(?:^|\s)(property|name|content)\s*=\s*(["'])(.*?)\2"#,
                                             options:[.caseInsensitive,.dotMatchesLineSeparators])
        var values = [String:String]()
        for tag in tags.matches(in:html,range:NSRange(html.startIndex...,in:html)).prefix(512) {
            var key: String?, value: String?
            for pair in attrs.matches(in:html,range:tag.range(at:1)) {
                if let k = Range(pair.range(at:1),in:html), let v = Range(pair.range(at:3),in:html) {
                    if html[k].lowercased() == "content" { value = String(html[v]) }
                    else { key = html[v].lowercased() }
                }
            }
            if let key, let value, values[key] == nil {
                values[key] = value.replacingOccurrences(of:"&quot;",with:"\"")
                    .replacingOccurrences(of:"&#39;",with:"'").replacingOccurrences(of:"&nbsp;",with:" ")
                    .replacingOccurrences(of:"&mdash;",with:"—").replacingOccurrences(of:"&amp;",with:"&")
            }
        }
        return values
    }

    private static func structuredRow(_ item: [String:Any], singleLink: String?) throws -> [String:Any] {
        guard let name = text(item["name"]), let person = artist(item["byArtist"] ?? item["artist"]),
              let link = linked(item["url"] ?? item["@id"] ?? singleLink) else { throw Issue.incomplete }
        var result: [String:Any] = ["title":name,"artist":person,"url":link]
        result["duration"] = item["duration"]
        result["coverURL"] = item["image"] ?? (item["inAlbum"] as? [String:Any])?["image"]
        result["explicit"] = item["isExplicit"] ?? item["explicit"] ?? item["contentRating"]
        return result
    }

    static func parse(_ data: Data, source: String) throws -> Playlist {
        guard let source = canonical(source) else { throw Issue.invalidLink }
        guard data.count <= maxBytes else { throw Issue.size }
        guard let html = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.windowsCP1251),
              !html.isEmpty else { throw Issue.unavailable }
        let single = source.hasPrefix("https://vk.com/audio")
        let tags = try meta(html)
        if let page = tags["og:url"], linked(page) != source { throw Issue.unavailable }
        let scripts = try NSRegularExpression(pattern: #"<script\b[^>]{0,2048}\btype\s*=\s*['"]application/ld\+json['"][^>]{0,2048}>(.*?)</script\s*>"#,
                                               options:[.caseInsensitive, .dotMatchesLineSeparators])
        for match in scripts.matches(in:html,range:NSRange(html.startIndex...,in:html)).prefix(20) {
            guard let range = Range(match.range(at:1),in:html),
                  let json = try? JSONSerialization.jsonObject(with: Data(html[range].utf8)) else { continue }
            let nodes = (json as? [String:Any])?["@graph"] as? [[String:Any]] ?? json as? [[String:Any]]
                ?? [json as? [String:Any] ?? [:]]
            for node in nodes {
                guard let kind = node["@type"] as? String else { continue }
                if let url = node["url"] ?? node["@id"], linked(url) != source { continue }
                if single, kind == "MusicRecording" {
                    let row = try structuredRow(node,singleLink: source)
                    return try parseVisibleRows([row],source:source,coverURL:tags["og:image"])
                }
                guard !single, ["MusicPlaylist","MusicAlbum"].contains(kind) else { continue }
                let tracks = node["track"] ?? node["tracks"]
                let list = tracks as? [String:Any]
                guard let items = (list?["itemListElement"] ?? tracks) as? [[String:Any]],
                      let expected = count(node["numTracks"] ?? list?["numberOfItems"]),
                      !items.isEmpty, items.count == expected, expected <= maxTracks else { throw Issue.incomplete }
                let rows = try items.enumerated().map { index, item -> [String:Any] in
                    if let position = item["position"], count(position) != index+1 { throw Issue.incomplete }
                    return try structuredRow(item["item"] as? [String:Any] ?? item,singleLink:nil)
                }
                return try parseVisibleRows(rows,source:source,title:text(node["name"]),
                                            coverURL:cover(node["image"]) ?? tags["og:image"],expectedCount:expected)
            }
        }
        guard single, ["music.song","music.track","audio"].contains(tags["og:type"]?.lowercased() ?? ""),
              let name = text(tags["og:title"]) else { throw Issue.unavailable }
        var title = name
        var person = artist(tags["music:musician"] ?? tags["music:artist"] ?? tags["og:audio:artist"])
        for separator in [" — ", " – ", " - "] {
            guard let split = name.range(of:separator) else { continue }
            let prefix = String(name[..<split.lowerBound])
            if person == nil || prefix.caseInsensitiveCompare(person ?? "") == .orderedSame {
                person = prefix
                title = String(name[split.upperBound...])
            }
            break
        }
        guard let person else { throw Issue.incomplete }
        var row: [String:Any] = ["title":title,"artist":person,"url":source]
        row["duration"] = tags["music:duration"] ?? tags["og:audio:duration"]
        row["explicit"] = tags["music:explicit"]
        return try parseVisibleRows([row],source:source,coverURL:tags["og:image"])
    }

    /// Runs on user request, in a WebKit isolated world. No tokens, scripts, cookie or stream URLs are read.
    static let visibleRowsScript = #"""
    (() => {
      const shown = el => el && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
      const text = (e,q) => (e.querySelector(q)?.innerText || '').trim().slice(0,301);
      const scopes = [...document.querySelectorAll('.audio_pl_snippet, .audio_page_layout, .audio_pl_edit_box, .audio_playlist, [data-testid="music_playlist"], main')].filter(shown);
      const root = scopes.find(e => e.querySelector('.audio_row, [data-testid="music_track"]')) || document;
      const all = [...root.querySelectorAll('.audio_row, [data-testid="music_track"]')].filter(shown);
      const rows = all.slice(0,10001).map(el => {
        const a = el.querySelector('a[href*="/audio"], a[href*="/music/track/"]');
        const id = (el.getAttribute('data-full-id') || '').match(/^-?\d+_\d+$/)?.[0];
        const url = id ? '/audio'+id : a?.pathname;
        const mark = el.querySelector('.audio_row__explicit, [aria-label="Explicit"], [title="Explicit"], [data-testid="explicit"]');
        return {url:url || '', title:text(el,'.audio_row__title_inner, .audio_row__title, [data-testid="music_track_title"]'),
                artist:text(el,'.audio_row__performers, .audio_row__performer, [data-testid="music_track_artist"]'),
                duration:text(el,'.audio_row__duration, [data-testid="music_track_duration"]') || null,
                explicit:shown(mark) ? true : null};
      });
      const heading = text(root,'h1, .audio_pl_snippet__title, .audio_page_layout__title, [data-testid="music_playlist_title"]') || text(document,'h1');
      const detail = text(root,'.audio_pl_snippet__stats, .audio_pl_snippet__info, .audio_page_layout__count, [data-testid="music_playlist_count"]');
      const count = detail.replace(/[\s\u00a0](?=\d)/g,'').match(/(?:^|\D)(\d{1,6})\s*(?:трек|аудиозапис|пес|track|song)/i)?.[1];
      return {title:heading, count:count || null, rows};
    })()
    """#

    // MARK: - Public page transport

    /// Blocking to match MusicImport.fetch. Call on the background import queue.
    static func fetch(_ raw: String) throws -> Playlist {
        try fetch(raw, configuration: .ephemeral)
    }

    static func fetch(_ raw: String, configuration: URLSessionConfiguration) throws -> Playlist {
        guard let source = canonical(raw), let url = URL(string: source) else { throw Issue.invalidLink }
        let bytes = try PageLoader().load(url, configuration: configuration)
        return try parse(bytes, source: source)
    }

    /// A locale or mobile redirect must still point to the exact same public recording or playlist.
    static func redirect(_ url: URL, source: String) -> URL? {
        guard canonical(url.absoluteString) == source, let host = url.host?.lowercased(),
              let normalized = URL(string: source) else { return nil }
        var path = normalized.path
        if url.path.hasPrefix("/music/track/") { path = path.replacingOccurrences(of: "/audio", with: "/music/track/") }
        if url.path.hasPrefix("/music/album/") { path = path.replacingOccurrences(of: "/music/playlist/", with: "/music/album/") }
        if url.path.hasPrefix("/audio_playlist") { path = path.replacingOccurrences(of: "/music/playlist/", with: "/audio_playlist") }
        return URL(string: "https://" + host + path)
    }

    /// Each loader owns one task. URLSession serializes its delegate calls and signals completion
    /// before the import queue reads the result. No response buffering beyond the explicit limit.
    private final class PageLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var redirects = 0
        private var bytes = Data()
        private var issue: Issue?

        private func request(for url: URL) -> URLRequest {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            request.setValue("text/html, application/xhtml+xml", forHTTPHeaderField: "Accept")
            return request
        }

        func load(_ url: URL, configuration: URLSessionConfiguration) throws -> Data {
            configuration.urlCache = nil
            configuration.urlCredentialStorage = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForResource = 14
            let session = Foundation.URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            session.dataTask(with: request(for: url)).resume()
            guard done.wait(timeout: .now() + 15) == .success else { throw Issue.timeout }
            if let issue { throw issue }
            return bytes
        }

        func urlSession(_ session: Foundation.URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard redirects < 4, let original = task.originalRequest?.url?.absoluteString,
                  let target = request.url, let clean = redirect(target, source: original) else {
                issue = .unavailable
                completionHandler(nil)
                return
            }
            redirects += 1
            completionHandler(self.request(for: clean))
        }

        func urlSession(_ session: Foundation.URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (Foundation.URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let final = http.url, let original = dataTask.originalRequest?.url?.absoluteString,
                  redirect(final, source: original) == final,
                  ["text/html", "application/xhtml+xml"].contains(http.mimeType ?? "") else {
                issue = .unavailable
                completionHandler(.cancel)
                return
            }
            guard response.expectedContentLength <= maxBytes else {
                issue = .size
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: Foundation.URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard issue == nil, data.count <= maxBytes - bytes.count else {
                issue = .size
                dataTask.cancel()
                return
            }
            bytes.append(data)
        }

        func urlSession(_ session: Foundation.URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if issue == nil, let error {
                issue = (error as? URLError)?.code == .timedOut ? .timeout : .network
            }
            done.signal()
        }
    }
}
