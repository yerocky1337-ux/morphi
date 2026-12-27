import Foundation

/// Only public metadata. No cookies, credentials, preview files or media URLs.
actor MusicCatalog {
    static let shared = MusicCatalog()
    typealias Lookup = @Sendable (URL) async throws -> Data
    private let lookup: Lookup
    private let delay: Bool
    private var nextRequest: [MusicVersion.Source:TimeInterval] = [:]
    private var cache: [MusicVersion.Query:Answer] = [:]
    private var deniedUntil: [MusicVersion.Source:TimeInterval] = [:]
    private struct Answer {
        let version: MusicVersion?
        let expires: TimeInterval
        let includesApple: Bool
    }
    enum Failure: Error { case unavailable, rejected, offline, tooLarge }
    init(lookup: Lookup? = nil) {
        self.delay = lookup == nil
        self.lookup = lookup ?? { try await MusicCatalog.read($0) }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: Foundation.URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let session: Foundation.URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 2
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 14
        return Foundation.URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    }()
    private static func read(_ url: URL) async throws -> Data {
        var request = URLRequest(url:url)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.unavailable }
        if [401,403,429].contains(http.statusCode) { throw Failure.rejected }
        guard http.statusCode == 200 else { throw Failure.unavailable }
        let limit = 2*1024*1024
        guard http.expectedContentLength <= limit else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.tooLarge }
            if data.count.isMultiple(of:4096) { try Task.checkCancellation() }
            data.append(byte)
        }
        return data
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func find(_ query: MusicVersion.Query, in source: MusicVersion.Source) async throws -> MusicVersion? {
        guard let url = MusicVersion.searchURL(query,source:source), (deniedUntil[source] ?? 0) <= now else {
            throw Failure.rejected
        }
        if delay {
            let time = max(nextRequest[source] ?? 0,now)
            nextRequest[source] = time + (source == .apple ? 3.2 : 1.0)
            if time > now {
                try await Task.sleep(nanoseconds:UInt64(max(0,time-now)*1_000_000_000))
            }
        }
        try Task.checkCancellation()
        let bytes: Data
        do {
            bytes = try await lookup(url)
        } catch Failure.rejected {
            deniedUntil[source] = now + 300
            throw Failure.rejected
        } catch let error as URLError where [.notConnectedToInternet,.networkConnectionLost,.cannotFindHost].contains(error.code) {
            throw Failure.offline
        }
        try Task.checkCancellation()
        let candidates: [MusicVersion]
        if source == .apple {
            guard let json = try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],
                  json["results"] is [[String:Any]] else { throw Failure.unavailable }
            candidates = MusicVersion.appleResults(bytes)
        } else {
            guard let root = try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],
                  let result = root["result"] as? [String:Any], result["error"] == nil else { throw Failure.unavailable }
            let tracks = result["tracks"] as? [String:Any]
            let list = tracks?["results"] as? [[String:Any]] ?? []
            candidates = list.prefix(40).compactMap { item in
                guard let track = YandexMusic.track(item), track.available, track.explicit == true else { return nil }
                return MusicVersion(source:.yandex,link:track.webURL,title:track.title,artist:track.artists,seconds:track.duration)
            }
        }
        return MusicVersion.best(candidates,for:query)
    }

    func resolve(_ query: MusicVersion.Query, apple: Bool = false) async throws -> MusicVersion? {
        guard query.searchable else { return nil }
        if let hit = cache[query], hit.expires > now, hit.includesApple || !apple || hit.version != nil {
            return hit.version
        }
        var answer: MusicVersion?
        var error: Error?
        do { answer = try await find(query,in:.yandex) }
        catch let issue { try Task.checkCancellation(); error = issue }
        if answer == nil && apple {
            do {
                answer = try await find(query,in:.apple)
                if answer != nil { error = nil }
            } catch let issue { try Task.checkCancellation(); error = issue }
        }
        try Task.checkCancellation()
        if let error { throw error }
        if cache.count >= 4096 { cache.removeAll(keepingCapacity:true) }
        cache[query] = Answer(version:answer,expires:now + (answer == nil ? 900 : 43200),includesApple:apple)
        return answer
    }
}
