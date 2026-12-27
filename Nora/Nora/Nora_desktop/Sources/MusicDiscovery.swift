import Foundation
import CryptoKit
import AVFoundation

/// Downloadable recordings with an explicit Creative Commons license.
enum MusicDiscovery {
    struct Track: Codable {
        let itemID: String
        let file: String
        let title: String
        let artist: String
        let license: URL?
        let bytes: Int64
        var direct: URL? = nil
        var website: URL? = nil
        var source: URL { website ?? direct ?? URL(string: "https://archive.org/details/")!.appendingPathComponent(itemID) }
        var downloadURL: URL {
            if let direct { return direct }
            var url = URL(string: "https://archive.org/download/")!.appendingPathComponent(itemID)
            for part in file.split(separator: "/") { url.appendPathComponent(String(part)) }
            return url
        }
        var filename: String {
            let hash = SHA256.hash(data: Data((direct?.absoluteString ?? (itemID + "/" + file)).utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
            let name = title.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
            return String(name.prefix(70)) + "-" + hash + "." + (file as NSString).pathExtension.lowercased()
        }
    }
    enum Failure: LocalizedError {
        case invalidResponse, unavailable, invalidAudio
        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "Каталог музыки вернул некорректный ответ. Повторите поиск позже."
            case .unavailable: return "Каталог музыки недоступен. Проверьте интернет и повторите поиск."
            case .invalidAudio: return "Файл не удалось проверить как аудиозапись. Он не добавлен в медиатеку."
            }
        }
    }
    static func websiteURL(_ input: String, query: String = "") -> URL? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 2_048 else { return nil }
        let candidate = raw.contains("://") ? raw : "https://" + raw
        guard let components = URLComponents(string: candidate), components.host?.contains("{query}") != true else { return nil }
        let escaped = String(query.prefix(200)).addingPercentEncoding(withAllowedCharacters:
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
        let expanded = candidate.replacingOccurrences(of: "{query}", with: escaped)
        guard let url = URL(string: expanded), isWebsite(url) else { return nil }
        if !query.isEmpty, sameWebsiteHost(url.host, "ru.hitmox.net"),
           !raw.contains("{query}"), url.path.isEmpty || url.path == "/",
           url.query == nil, var search = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            search.path = "/search"
            search.percentEncodedQuery = "q=" + escaped
            search.fragment = nil
            return search.url
        }
        return url
    }

    static func isWebsite(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return host.contains(".") && !host.hasSuffix(".local") && !host.hasSuffix(".localhost")
            && host.split(separator: ".").last?.first?.isLetter == true
    }

    static func sameWebsiteHost(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return false }
        let left = lhs.lowercased()
        let right = rhs.lowercased()
        return left == right || left == "www." + right || right == "www." + left
    }

    static func directTrack(_ url: URL, source: URL? = nil, title: String? = nil, artist: String = "") -> Track? {
        guard isWebsite(url), ["mp3", "m4a", "flac", "wav", "aac", "ogg", "opus", "aiff"].contains(url.pathExtension.lowercased()) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return Track(itemID: "", file: url.lastPathComponent, title: String((title ?? name).prefix(200)),
                     artist: String(artist.prefix(200)), license: nil, bytes: 0, direct: url, website: source)
    }

    static func websiteTracks(_ html: String, page: URL, query: String) -> [Track] {
        guard let anchors = try? NSRegularExpression(pattern: #"(?is)<a\b[^>]*?\s+href\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))[^>]*>(.*?)</a\s*>"#) else { return [] }
        let source = html as NSString
        let terms = query.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var results: [Track] = []
        var seen = Set<URL>()
        func append(_ raw: String, title: String, artist: String = "") {
            let href = raw.replacingOccurrences(of: "&amp;", with: "&")
            guard let url = URL(string: href, relativeTo: page)?.absoluteURL,
                  sameWebsiteHost(url.host, page.host),
                  let track = directTrack(url, source: page, title: title.isEmpty ? nil : title, artist: artist),
                  terms.allSatisfy({ (artist + " " + title + " " + url.lastPathComponent).localizedCaseInsensitiveContains($0) }),
                  seen.insert(url).inserted else { return }
            results.append(track)
        }
        if sameWebsiteHost(page.host, "ru.hitmox.net") {
            guard let items = try? NSRegularExpression(pattern: #"(?is)<li\b[^>]*?\s+data-musmeta\s*=\s*(?:'([^']+)'|"([^"]+)")[^>]*>(.*?)</li\s*>"#) else { return results }
            items.enumerateMatches(in: html, range: NSRange(location: 0, length: source.length)) { match, _, stop in
                guard let match else { return }
                let metadataRange = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
                let metadata = source.substring(with: metadataRange)
                    .replacingOccurrences(of: "&quot;", with: "\"")
                    .replacingOccurrences(of: "&#39;", with: "'")
                    .replacingOccurrences(of: "&amp;", with: "&")
                guard let item = (try? JSONSerialization.jsonObject(with: Data(metadata.utf8))) as? [String: Any] else { return }
                anchors.enumerateMatches(in: html, range: match.range(at: 3)) { link, _, stopLinks in
                    guard let link, let range = (1...3).map({ link.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { return }
                    let href = source.substring(with: range)
                    guard let url = URL(string: href, relativeTo: page)?.absoluteURL,
                          sameWebsiteHost(url.host, page.host), url.path.hasPrefix("/get/music/") else { return }
                    append(href, title: item["title"] as? String ?? "", artist: item["artist"] as? String ?? "")
                    stopLinks.pointee = true
                }
                if results.count >= 80 { stop.pointee = true }
            }
        }
        anchors.enumerateMatches(in: html, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard results.count < 80 else { stop.pointee = true; return }
            guard let match, let linkRange = (1...3).map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { return }
            let title = source.substring(with: match.range(at: 4)).replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            append(source.substring(with: linkRange), title: title)
            if results.count >= 80 { stop.pointee = true }
        }
        guard let media = try? NSRegularExpression(pattern: #"(?is)<(?:audio|source)\b[^>]*?\s+src\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))"#) else { return results }
        media.enumerateMatches(in: html, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard results.count < 80 else { stop.pointee = true; return }
            guard let match, let linkRange = (1...3).map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { return }
            append(source.substring(with: linkRange), title: "")
        }
        return results
    }

    static func searchWebsite(_ input: String, query: String) async throws -> [Track] {
        guard let url = websiteURL(input, query: query) else { throw Failure.unavailable }
        if let track = directTrack(url) {
            let terms = query.split { !$0.isLetter && !$0.isNumber }
            return terms.allSatisfy { track.title.localizedCaseInsensitiveContains(String($0)) } ? [track] : []
        }
        if url.host == "archive.org", url.pathComponents.count == 3, url.pathComponents[1] == "details" {
            let id = url.pathComponents[2]
            guard validID(id) else { return [] }
            let data = try await fetch(URL(string: "https://archive.org/metadata/")!.appendingPathComponent(id))
            let candidates = try tracks(data, itemID: id)
            let terms = query.split { !$0.isLetter && !$0.isNumber }
            return candidates.filter { track in
                terms.allSatisfy { (track.title + " " + track.artist).localizedCaseInsensitiveContains(String($0)) }
            }
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: request, delegate: MusicWebsiteRedirect(host: url.host))
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let page = response.url, sameWebsiteHost(page.host, url.host), isWebsite(page),
              response.mimeType == "text/html" || response.mimeType == "application/xhtml+xml" else { throw Failure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2 * 1024 * 1024 else { throw Failure.invalidResponse }
            data.append(byte)
        }
        return websiteTracks(String(decoding: data, as: UTF8.self), page: page, query: query)
    }

    static func firstAvailable<Source>(_ sources: [Source], load: (Source) async throws -> [Track]) async throws -> [Track] {
        var completed = false
        var lastError: Error?
        for source in sources {
            try Task.checkCancellation()
            do {
                let tracks = try await load(source)
                try Task.checkCancellation()
                if !tracks.isEmpty { return tracks }
                completed = true
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        if !completed, let lastError { throw lastError }
        return []
    }

    static let maximumBytes: Int64 = 120 * 1024 * 1024
    static func searchURL(_ query: String) -> URL {
        let literal = String(query.prefix(200)).replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var url = URLComponents(string: "https://archive.org/advancedsearch.php")!
        url.queryItems = [
            URLQueryItem(name: "q", value: "mediatype:audio AND (title:\"\(literal)\" OR creator:\"\(literal)\") AND licenseurl:*"),
            URLQueryItem(name: "fl[]", value: "identifier"), URLQueryItem(name: "rows", value: "12"),
            URLQueryItem(name: "output", value: "json"),
        ]
        return url.url!
    }
    static func itemIDs(_ data: Data) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any], let docs = response["docs"] as? [[String: Any]] else {
            throw Failure.invalidResponse
        }
        return docs.compactMap { $0["identifier"] as? String }.filter(validID).prefix(12).map { $0 }
    }
    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 200 && value != "." && value != ".."
            && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-").contains($0) }
    }
    static func tracks(_ data: Data, itemID: String) throws -> [Track] {
        guard validID(itemID), let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["metadata"] as? [String: Any], let files = root["files"] as? [[String: Any]] else {
            throw Failure.invalidResponse
        }
        func text(_ value: Any?) -> String {
            if let value = value as? String { return value }
            return (value as? [String])?.joined(separator: ", ") ?? ""
        }
        func isRestricted(_ value: Any?) -> Bool {
            if let number = value as? NSNumber { return number.boolValue }
            return ["true", "1"].contains(text(value).lowercased())
        }
        guard !isRestricted(root["is_dark"]), !isRestricted(root["nodownload"]), !isRestricted(meta["nodownload"]),
              !isRestricted(meta["access-restricted-item"]), text(meta["mediatype"]) == "audio",
              let license = URL(string: text(meta["licenseurl"])), ["https", "http"].contains(license.scheme ?? ""),
              ["creativecommons.org", "www.creativecommons.org"].contains(license.host?.lowercased() ?? ""),
              (license.path.hasPrefix("/licenses/") || license.path.hasPrefix("/publicdomain/")) else { return [] }
        var seen = Set<String>()
        let ordered = files.sorted {
            let left = ($0["name"] as? String ?? "").lowercased().hasSuffix(".mp3")
            let right = ($1["name"] as? String ?? "").lowercased().hasSuffix(".mp3")
            return left && !right
        }
        return ordered.compactMap { file in
            let name = text(file["name"])
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.isEmpty, name.count < 500, !name.contains("\\"),
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                  ["mp3", "m4a", "ogg", "flac", "wav"].contains((name as NSString).pathExtension.lowercased()),
                  !isRestricted(file["private"]), let size = Int64(text(file["size"])), size > 0, size <= maximumBytes else { return nil }
            let original = text(file["original"])
            guard seen.insert(original.isEmpty ? name : original).inserted else { return nil }
            let rawTitle = text(file["title"])
            let title = rawTitle.isEmpty ? (name as NSString).lastPathComponent : rawTitle
            return Track(itemID: itemID, file: name, title: String(title.prefix(200)),
                         artist: String(text(meta["creator"]).prefix(200)), license: license, bytes: size)
        }.prefix(40).map { $0 }
    }
    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode), data.count <= 8 * 1024 * 1024 else {
            throw Failure.unavailable
        }
        return data
    }
    static func search(_ query: String) async throws -> [Track] {
        let ids = try itemIDs(await fetch(searchURL(query)))
        return try await withThrowingTaskGroup(of: [Track].self) { group in
            for id in ids {
                group.addTask {
                    let url = URL(string: "https://archive.org/metadata/")!.appendingPathComponent(id)
                    return try tracks(await fetch(url), itemID: id)
                }
            }
            var result: [Track] = []
            for try await tracks in group { result += tracks }
            try Task.checkCancellation()
            return Array(result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.prefix(80))
        }
    }
}

final class MusicWebsiteRedirect: NSObject, URLSessionTaskDelegate {
    private let host: String?
    init(host: String?) { self.host = host?.lowercased() }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, MusicDiscovery.isWebsite(url), MusicDiscovery.sameWebsiteHost(url.host, host) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Enforce download size and destination hosts while the transfer is in progress.
final class MusicDiscoveryDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private let track: MusicDiscovery.Track
    private let completion: (Result<URL, Error>) -> Void
    private let progress: (Double) -> Void
    private let finishLock = NSLock()
    private var cancelled = false
    private var finished = false

    init(track: MusicDiscovery.Track, progress: @escaping (Double) -> Void, completion: @escaping (Result<URL, Error>) -> Void) {
        self.track = track
        self.progress = progress
        self.completion = completion
        super.init()
    }
    func start() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        task = session.downloadTask(with: track.downloadURL)
        task?.resume()
    }
    func cancel() {
        finishLock.lock()
        cancelled = true
        finishLock.unlock()
        task?.cancel()
    }
    private func finish(_ result: Result<URL, Error>) {
        finishLock.lock()
        guard !finished else { finishLock.unlock(); return }
        finished = true
        finishLock.unlock()
        session?.finishTasksAndInvalidate()
        session = nil
        DispatchQueue.main.async { self.completion(result) }
    }
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "archive.org" || host.hasSuffix(".archive.org")
    }
    static func allowsWebsiteDownload(_ url: URL?, from direct: URL) -> Bool {
        guard let url, MusicDiscovery.isWebsite(url) else { return false }
        if MusicDiscovery.sameWebsiteHost(url.host, direct.host) { return true }
        return MusicDiscovery.sameWebsiteHost(direct.host, "ru.hitmox.net")
            && direct.path.hasPrefix("/get/music/")
            && url.host?.lowercased().range(of: #"^cdn[0-9]+\.deliciousoranges\.com$"#, options: .regularExpression) != nil
            && url.pathExtension.lowercased() == "mp3"
    }
    private func accepts(_ url: URL?) -> Bool {
        guard let direct = track.direct else { return Self.allowed(url) }
        return Self.allowsWebsiteDownload(url, from: direct)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(accepts(request.url) ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= MusicDiscovery.maximumBytes,
              totalBytesExpectedToWrite <= MusicDiscovery.maximumBytes else { downloadTask.cancel(); return }
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : track.bytes
        let fraction = expected > 0 ? min(1, Double(totalBytesWritten) / Double(expected)) : -1
        DispatchQueue.main.async { self.progress(fraction) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  accepts(response.url), response.mimeType?.contains("text/") != true,
                  response.mimeType?.contains("json") != true,
                  let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= MusicDiscovery.maximumBytes else { throw MusicDiscovery.Failure.invalidAudio }
            let extensionName = (track.file as NSString).pathExtension
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(extensionName)
            try FileManager.default.moveItem(at: location, to: temporary)
            // URLSession removes the source when the delegate returns. Only ownership
            // transfer is synchronous. AVFoundation loads the tracks off the callback.
            Task { await self.validateAndStore(temporary) }
        } catch { finish(.failure(error)) }
    }
    private func validateAndStore(_ temporary: URL) async {
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            let asset = AVURLAsset(url: temporary)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let video = try await asset.loadTracks(withMediaType: .video)
            guard !audio.isEmpty, video.isEmpty else { throw MusicDiscovery.Failure.invalidAudio }
            try persist(temporary)
        } catch { finish(.failure(error)) }
    }
    private func persist(_ temporary: URL) throws {
        finishLock.lock()
        guard !finished, !cancelled else { finishLock.unlock(); throw URLError(.cancelled) }
        finishLock.unlock()
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora/MusicDownloads", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(track.filename)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        try JSONEncoder().encode(track).write(to: destination.appendingPathExtension("source.json"), options: .atomic)
        finish(.success(destination))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
