import Foundation

private final class StubLyrics: URLProtocol {
    static var paths = [String]()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "lrclib.net",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { fatalError() }
        precondition(Set(query.map(\.name)) == Set(["artist_name","track_name","duration","album_name"]))
        precondition(query.first { $0.name == "track_name" }?.value == "Трек")
        Self.paths.append(url.path)
        let data = url.path == "/api/get" ? #"{"plainLyrics":"simple","duration":119}"#
            : #"[{"syncedLyrics":"[00:02]timed","duration":120}]"#
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

let cfg = URLSessionConfiguration.ephemeral
cfg.protocolClasses = [StubLyrics.self]
let session = URLSession(configuration: cfg)
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: dir) }
let lib = LyricsLibrary(directory: dir, session: session)
let query = LyricsLibrary.Query(title:"Трек (live)", artist:"Автор", album:"Альбом", duration:119.7)
let now = Date()
let a = try await lib.lookup(query, now: now)
let b = try await lib.lookup(query, now: now.addingTimeInterval(60))
let disk = LyricsLibrary(directory: dir, session: session)
let c = try await disk.lookup(query, now: now.addingTimeInterval(6 * 86400))
precondition([a,b,c].allSatisfy { $0?.lines.first?.text == "timed" })
precondition(StubLyrics.paths == ["/api/get","/api/search"])
_ = try await disk.lookup(query, now: now.addingTimeInterval(7 * 86400))
precondition(StubLyrics.paths.count == 4)
print("PASS: lyrics metadata only, GET → search, memory, disk, seven-day expiration")
