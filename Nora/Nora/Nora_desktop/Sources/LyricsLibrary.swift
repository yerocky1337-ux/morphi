import Foundation
import CryptoKit

/// В кэш попадают только результаты LRCLIB. Путь к файлу и импортированный текст сюда не передаются.
actor LyricsLibrary {
    static let shared = LyricsLibrary()
    struct Query: Codable, Sendable {
        let title: String
        let artist: String
        let album: String
        let seconds: Int?

        init(title: String, artist: String, album: String, duration: Double) {
            self.title = TimedLyrics.cleanTitle(title)
            self.artist = artist
            self.album = album
            seconds = duration.isFinite && duration > 1 && duration < 86400 ? Int(duration.rounded()) : nil
        }

        func endpoint(search: Bool, artistName: String) -> URL? {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "lrclib.net"
            url.path = search ? "/api/search" : "/api/get"
            var items = [URLQueryItem(name: "track_name", value: title)]
            if !artistName.isEmpty { items.append(.init(name: "artist_name", value: artistName)) }
            if !album.isEmpty { items.append(.init(name: "album_name", value: album)) }
            if let seconds { items.append(.init(name: "duration", value: String(seconds))) }
            url.queryItems = items
            return url.url
        }
    }

    private struct Entry: Codable {
        let expires: Date
        let value: TimedLyrics
    }
    private var memory: [String: Entry] = [:]
    private let directory: URL
    private let session: URLSession

    init(directory: URL? = nil, session: URLSession = .shared) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nora/Lyrics", isDirectory: true)
        self.session = session
    }

    func lookup(_ query: Query, now: Date = Date()) async throws -> TimedLyrics? {
        guard !query.title.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let key = SHA256.hash(data: try encoder.encode(query)).map { String(format: "%02x", $0) }.joined()
        if let hit = memory[key], hit.expires > now { return hit.value }
        let file = directory.appendingPathComponent(key)
        if let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode(Entry.self, from: data),
           entry.expires > now {
            remember(entry, key: key)
            return entry.value
        }
        let primary = String(query.artist.prefix { $0 != "," }).trimmingCharacters(in: .whitespaces)
        let duration = Double(query.seconds ?? 0)
        var fallback: TimedLyrics?
        var failure: Error?
        let artists = query.artist == primary ? [primary] : [query.artist, primary]
        outer: for search in [false, true] {
            for name in artists {
                try Task.checkCancellation()
                guard (search || !name.isEmpty), let url = query.endpoint(search: search, artistName: name) else { continue }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
                request.setValue("NoraDesktop", forHTTPHeaderField: "User-Agent")
                do {
                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                    if http.statusCode == 404 { continue }
                    guard http.statusCode == 200, data.count <= 4_194_304 else { throw URLError(.badServerResponse) }
                    let result = search
                        ? TimedLyrics.searchResponse(data, duration: duration, title: query.title, artist: name)
                        : TimedLyrics.response(data, duration: duration, allowsPlain: true)
                    guard let value = result else { continue }
                    if value.hasTimedLines || value.instrumental { fallback = value; break outer }
                    if fallback == nil { fallback = value }
                } catch {
                    failure = error
                    if (error as? URLError)?.code == .notConnectedToInternet { break outer }
                }
            }
        }
        try Task.checkCancellation()
        guard let value = fallback else {
            if let failure { throw failure }
            return nil
        }
        let entry = Entry(expires: now.addingTimeInterval(7 * 86400), value: value)
        remember(entry, key: key)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? encoder.encode(entry).write(to: file, options: .atomic)
        return value
    }

    private func remember(_ entry: Entry, key: String) {
        if memory.count >= 40, let first = memory.min(by: { $0.value.expires < $1.value.expires })?.key {
            memory[first] = nil
        }
        memory[key] = entry
    }
}
