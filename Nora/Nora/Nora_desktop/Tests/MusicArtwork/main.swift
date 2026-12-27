import AppKit
import ImageIO

// A private URLSession plus a protocol double keeps these tests entirely offline.
private final class Fixture: URLProtocol {
    static let lock = NSLock()
    static var bytes = Data()
    static var calls = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "artwork.invalid")
        Self.lock.lock()
        Self.calls += 1
        let image = Self.bytes
        Self.lock.unlock()
        let status = url.path == "/missing" ? 404 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private func awaitCallbacks(_ count: Int, _ load: (@escaping MusicArtwork.Completion) -> Void) -> [CGImage?] {
    var replies: [CGImage?] = []
    for _ in 0..<count {
        load { image in
            precondition(Thread.isMainThread)
            replies.append(image)
        }
    }
    let deadline = Date().addingTimeInterval(10)
    while replies.count < count && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(replies.count == count, "Each subscriber should receive exactly one result")
    return replies
}

MainActor.assumeIsolated {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("art-test-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let context = CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
    let source = dir.appendingPathComponent("sample.png")
    let png = CGImageDestinationCreateWithURL(source as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(png, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(png))
    Fixture.bytes = try! Data(contentsOf: source)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    config.urlCache = nil
    let network = URLSession(configuration: config)
    defer { network.invalidateAndCancel() }
    let folder = dir.appendingPathComponent("cache")
    let covers = MusicArtwork(folder: folder, session: network)
    let local = awaitCallbacks(16) { covers.local("sample.png", directory: dir, completion: $0) }
    precondition(local.allSatisfy { $0?.width == 256 && $0?.height == 128 && $0 === local[0] })
    for name in ["", "..", "/sample.png", "../sample.png", "absent.jpg"] {
        precondition(awaitCallbacks(1) { covers.local(name, directory: dir, completion: $0) }[0] == nil)
    }
    precondition(awaitCallbacks(1) { covers.remote("file:///sample.png", completion: $0) }[0] == nil)
    let url = "https://artwork.invalid/art"
    let shared = awaitCallbacks(50) { covers.remote(url, completion: $0) }
    precondition(shared.allSatisfy { $0?.width == 1024 && $0?.height == 512 && $0 === shared[0] })
    precondition(Fixture.calls == 1)
    precondition(awaitCallbacks(1) { covers.remote(url, completion: $0) }[0] === shared[0])
    let fromDisk = MusicArtwork(folder: folder, session: network)
    precondition(awaitCallbacks(1) { fromDisk.remote(url, completion: $0) }[0]?.width == 1024)
    precondition(Fixture.calls == 1)
    let files = try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    precondition(files.count == 1)
    try! Data("corrupt".utf8).write(to: files[0])
    let retry = MusicArtwork(folder: folder, session: network)
    precondition(awaitCallbacks(3) { retry.remote(url, completion: $0) }.allSatisfy { $0 != nil })
    precondition(Fixture.calls == 2)
    for _ in 0..<2 {
        let failed = awaitCallbacks(3) { retry.remote("https://artwork.invalid/missing", completion: $0) }
        precondition(failed.allSatisfy { $0 == nil })
    }
    precondition(Fixture.calls == 4)
    print("PASS: artwork coalescing, main-thread delivery, thumbnail sizing, memory and disk cache, recovery and 404 retries")
}
